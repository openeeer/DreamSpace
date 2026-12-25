package httpapi

import (
	"compress/gzip"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"dreamspace/backend/internal/ai"
	"dreamspace/backend/internal/auth"
	"dreamspace/backend/internal/config"
	"dreamspace/backend/internal/db"
	"dreamspace/backend/internal/dreams"
	"dreamspace/backend/internal/jobs"

	"github.com/go-chi/chi/v5"
	"github.com/go-chi/chi/v5/middleware"
	"github.com/google/uuid"
)

type ctxKey string

const userIDKey ctxKey = "uid"

type Server struct {
	cfg        config.Config
	dbStore    *db.Store
	authSvc    *auth.Service
	dreamStore *dreams.Store
	jobMgr     *jobs.Manager
	aiClient   *ai.Client
	limiter    *rateLimiter
}

func NewServer(cfg config.Config, dbStore *db.Store, authSvc *auth.Service, dreamStore *dreams.Store, jobMgr *jobs.Manager, aiClient *ai.Client) *Server {
	return &Server{
		cfg:        cfg,
		dbStore:    dbStore,
		authSvc:    authSvc,
		dreamStore: dreamStore,
		jobMgr:     jobMgr,
		aiClient:   aiClient,
		limiter:    newRateLimiter(30, time.Minute),
	}
}

func (s *Server) Router() http.Handler {
	r := chi.NewRouter()
	r.Use(middleware.RequestID)
	r.Use(middleware.RealIP)
	r.Use(middleware.Recoverer)
	r.Use(s.corsMiddleware)
	r.Use(gzipMiddleware)

	r.Get("/healthz", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{
			"status":       "ok",
			"aiConfigured": s.aiClient.Configured(),
			"time":         time.Now().UTC().Format(time.RFC3339),
		})
	})

	r.Route("/v1", func(r chi.Router) {
		// Public auth endpoints (rate-limited)
		r.Group(func(r chi.Router) {
			r.Use(s.rateLimitMiddleware)
			r.Post("/auth/register", s.handleRegister)
			r.Post("/auth/login", s.handleLogin)
			r.Post("/auth/refresh", s.handleRefresh)
			r.Post("/auth/logout", s.handleLogout)
		})

		// Authenticated endpoints
		r.Group(func(r chi.Router) {
			r.Use(s.authMiddleware)

			r.Get("/me", s.handleGetMe)
			r.Patch("/me", s.handlePatchMe)
			r.Delete("/account", s.handleDeleteAccount)

			r.Post("/sync/push", s.handleSyncPush)
			r.Get("/sync/pull", s.handleSyncPull)

			r.Post("/dreams/{id}/audio", s.handleUploadAudio)
			r.Post("/dreams/{id}/process", s.handleProcessDream)
			r.Get("/dreams/{id}/job", s.handleGetDreamJob)
			r.Post("/dreams/{id}/retry-failed", s.handleRetryDreamJob)

			r.Get("/jobs/{jobId}", s.handleGetJob)
			r.Post("/jobs/{jobId}/retry", s.handleRetryJob)
			r.Get("/jobs/{jobId}/events", s.handleJobEvents)

			r.Get("/covers/{coverId}", s.handleGetCover)
		})
	})

	return r
}

// --- Auth handlers ---

func (s *Server) handleRegister(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Email       string `json:"email"`
		Password    string `json:"password"`
		DisplayName string `json:"displayName"`
		Locale      string `json:"locale"`
		DeviceName  string `json:"deviceName"`
	}
	if err := decodeJSON(r, &req, 32<<10); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "Invalid request body")
		return
	}
	pair, err := s.authSvc.Register(r.Context(), req.Email, req.Password, req.DisplayName, req.Locale, req.DeviceName)
	if err != nil {
		switch {
		case errors.Is(err, auth.ErrInvalidEmail):
			writeError(w, http.StatusBadRequest, "invalid_email", err.Error())
		case errors.Is(err, auth.ErrWeakPassword):
			writeError(w, http.StatusBadRequest, "weak_password", err.Error())
		case errors.Is(err, auth.ErrEmailTaken):
			writeError(w, http.StatusConflict, "email_taken", err.Error())
		default:
			log.Printf("register error: %v", err)
			writeError(w, http.StatusInternalServerError, "internal_error", "Could not register")
		}
		return
	}
	writeJSON(w, http.StatusCreated, pair)
}

func (s *Server) handleLogin(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Email      string `json:"email"`
		Password   string `json:"password"`
		DeviceName string `json:"deviceName"`
	}
	if err := decodeJSON(r, &req, 32<<10); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "Invalid request body")
		return
	}
	pair, err := s.authSvc.Login(r.Context(), req.Email, req.Password, req.DeviceName)
	if err != nil {
		if errors.Is(err, auth.ErrInvalidCredentials) {
			writeError(w, http.StatusUnauthorized, "invalid_credentials", err.Error())
			return
		}
		log.Printf("login error: %v", err)
		writeError(w, http.StatusInternalServerError, "internal_error", "Could not sign in")
		return
	}
	writeJSON(w, http.StatusOK, pair)
}

func (s *Server) handleRefresh(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RefreshToken string `json:"refreshToken"`
		DeviceName   string `json:"deviceName"`
	}
	if err := decodeJSON(r, &req, 16<<10); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "Invalid request body")
		return
	}
	pair, err := s.authSvc.Refresh(r.Context(), req.RefreshToken, req.DeviceName)
	if err != nil {
		if errors.Is(err, auth.ErrInvalidToken) {
			writeError(w, http.StatusUnauthorized, "invalid_refresh_token", err.Error())
			return
		}
		log.Printf("refresh error: %v", err)
		writeError(w, http.StatusInternalServerError, "internal_error", "Could not refresh token")
		return
	}
	writeJSON(w, http.StatusOK, pair)
}

func (s *Server) handleLogout(w http.ResponseWriter, r *http.Request) {
	var req struct {
		RefreshToken string `json:"refreshToken"`
	}
	_ = decodeJSON(r, &req, 16<<10)
	_ = s.authSvc.Logout(r.Context(), req.RefreshToken)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *Server) handleGetMe(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	user, err := s.authSvc.GetUser(r.Context(), uid)
	if err != nil {
		writeError(w, http.StatusNotFound, "user_not_found", "User not found")
		return
	}
	writeJSON(w, http.StatusOK, user)
}

func (s *Server) handlePatchMe(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	var req struct {
		DisplayName *string `json:"displayName"`
		Locale      *string `json:"locale"`
	}
	if err := decodeJSON(r, &req, 16<<10); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "Invalid request body")
		return
	}
	user, err := s.authSvc.UpdateProfile(r.Context(), uid, req.DisplayName, req.Locale)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "internal_error", "Could not update profile")
		return
	}
	writeJSON(w, http.StatusOK, user)
}

func (s *Server) handleDeleteAccount(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	if err := s.authSvc.DeleteAccount(r.Context(), uid); err != nil {
		if errors.Is(err, auth.ErrUserNotFound) {
			writeError(w, http.StatusNotFound, "user_not_found", "User not found")
			return
		}
		log.Printf("delete account error: %v", err)
		writeError(w, http.StatusInternalServerError, "internal_error", "Could not delete account")
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"deleted": true})
}

// --- Sync handlers ---

func (s *Server) handleSyncPush(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	idemKey := strings.TrimSpace(r.Header.Get("Idempotency-Key"))
	if idemKey != "" {
		if code, body, ok := s.lookupIdempotency(r.Context(), uid, idemKey); ok {
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			w.WriteHeader(code)
			_, _ = w.Write([]byte(body))
			return
		}
	}

	var req dreams.SyncPushRequest
	if err := decodeJSON(r, &req, 8<<20); err != nil {
		writeError(w, http.StatusBadRequest, "invalid_json", "Invalid sync payload")
		return
	}
	resp, err := s.dreamStore.Push(r.Context(), uid, req)
	if err != nil {
		log.Printf("sync push error (uid=%s): %v", uid, err)
		writeError(w, http.StatusInternalServerError, "sync_failed", "Could not apply sync changes")
		return
	}
	if idemKey != "" {
		s.saveIdempotency(r.Context(), uid, idemKey, "/v1/sync/push", http.StatusOK, resp)
	}
	writeJSON(w, http.StatusOK, resp)
}

func (s *Server) handleSyncPull(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	since, _ := strconv.ParseInt(r.URL.Query().Get("since"), 10, 64)
	limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
	resp, err := s.dreamStore.Pull(r.Context(), uid, since, limit)
	if err != nil {
		log.Printf("sync pull error (uid=%s): %v", uid, err)
		writeError(w, http.StatusInternalServerError, "sync_failed", "Could not pull changes")
		return
	}
	writeJSON(w, http.StatusOK, resp)
}

// --- Voice dictation & AI processing handlers ---

func (s *Server) handleUploadAudio(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	dreamID := strings.TrimSpace(chi.URLParam(r, "id"))
	if dreamID == "" || len(dreamID) > 64 {
		writeError(w, http.StatusBadRequest, "invalid_dream_id", "Invalid dream id")
		return
	}

	maxBytes := s.cfg.MaxAudioMB << 20
	r.Body = http.MaxBytesReader(w, r.Body, maxBytes+1<<20)
	if err := r.ParseMultipartForm(maxBytes); err != nil {
		writeError(w, http.StatusRequestEntityTooLarge, "audio_too_large", fmt.Sprintf("Audio exceeds %d MB limit", s.cfg.MaxAudioMB))
		return
	}
	file, header, err := r.FormFile("audio")
	if err != nil {
		writeError(w, http.StatusBadRequest, "missing_audio", "Multipart field 'audio' is required")
		return
	}
	defer file.Close()

	ext := strings.ToLower(filepath.Ext(header.Filename))
	if ext == "" || len(ext) > 8 {
		ext = ".m4a"
	}
	targetPath := filepath.Join(s.cfg.AudioDir, fmt.Sprintf("%s_%s%s", dreamID, uuid.NewString()[:8], ext))
	outFile, err := os.OpenFile(targetPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		log.Printf("create temp audio error: %v", err)
		writeError(w, http.StatusInternalServerError, "storage_error", "Could not store audio")
		return
	}
	written, copyErr := io.Copy(outFile, io.LimitReader(file, maxBytes+1))
	_ = outFile.Close()
	if copyErr != nil || written == 0 || written > maxBytes {
		_ = os.Remove(targetPath)
		writeError(w, http.StatusBadRequest, "invalid_audio", "Audio file is empty or exceeds size limit")
		return
	}

	dreamDate := strings.TrimSpace(r.FormValue("date"))
	locale := strings.TrimSpace(r.FormValue("locale"))
	if locale == "" {
		if u, err := s.authSvc.GetUser(r.Context(), uid); err == nil {
			locale = u.Locale
		}
	}
	mimeType := header.Header.Get("Content-Type")
	if mimeType == "" {
		mimeType = "audio/mp4"
	}

	if err := s.dreamStore.EnsureDreamForAudio(r.Context(), uid, dreamID, dreamDate); err != nil {
		_ = os.Remove(targetPath)
		log.Printf("ensure dream for audio error: %v", err)
		writeError(w, http.StatusInternalServerError, "db_error", "Could not prepare dream")
		return
	}

	job, err := s.jobMgr.EnqueueAudioJob(r.Context(), uid, dreamID, targetPath, mimeType, locale)
	if err != nil {
		_ = os.Remove(targetPath)
		log.Printf("enqueue audio job error: %v", err)
		writeError(w, http.StatusInternalServerError, "queue_error", "Could not enqueue processing job")
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (s *Server) handleProcessDream(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	dreamID := strings.TrimSpace(chi.URLParam(r, "id"))
	if dreamID == "" {
		writeError(w, http.StatusBadRequest, "invalid_dream_id", "Invalid dream id")
		return
	}

	var req struct {
		Locale string `json:"locale"`
	}
	_ = decodeJSON(r, &req, 16<<10)

	if _, err := s.dreamStore.GetDream(r.Context(), uid, dreamID); err != nil {
		if errors.Is(err, dreams.ErrNotFound) {
			writeError(w, http.StatusNotFound, "dream_not_found", "Dream must be synced before processing")
			return
		}
		writeError(w, http.StatusInternalServerError, "db_error", "Could not load dream")
		return
	}

	locale := req.Locale
	if locale == "" {
		if u, err := s.authSvc.GetUser(r.Context(), uid); err == nil {
			locale = u.Locale
		}
	}

	job, err := s.jobMgr.EnqueueTextJob(r.Context(), uid, dreamID, locale)
	if err != nil {
		log.Printf("enqueue text job error: %v", err)
		writeError(w, http.StatusInternalServerError, "queue_error", "Could not enqueue processing job")
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (s *Server) handleGetJob(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	jobID := chi.URLParam(r, "jobId")
	job, err := s.jobMgr.GetJob(r.Context(), uid, jobID)
	if err != nil {
		if errors.Is(err, jobs.ErrJobNotFound) {
			writeError(w, http.StatusNotFound, "job_not_found", "Job not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "db_error", "Could not load job")
		return
	}
	writeJSON(w, http.StatusOK, job)
}

func (s *Server) handleGetDreamJob(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	dreamID := strings.TrimSpace(chi.URLParam(r, "id"))
	job, err := s.jobMgr.GetLatestJobForDream(r.Context(), uid, dreamID)
	if err != nil {
		if errors.Is(err, jobs.ErrJobNotFound) {
			writeError(w, http.StatusNotFound, "job_not_found", "No processing job for dream")
			return
		}
		writeError(w, http.StatusInternalServerError, "db_error", "Could not load job")
		return
	}
	writeJSON(w, http.StatusOK, job)
}

func (s *Server) handleRetryJob(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	jobID := chi.URLParam(r, "jobId")
	job, err := s.jobMgr.RetryFailedSteps(r.Context(), uid, jobID)
	if err != nil {
		if errors.Is(err, jobs.ErrJobNotFound) {
			writeError(w, http.StatusNotFound, "job_not_found", "Job not found")
			return
		}
		writeError(w, http.StatusInternalServerError, "retry_error", "Could not retry failed step")
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (s *Server) handleRetryDreamJob(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	dreamID := strings.TrimSpace(chi.URLParam(r, "id"))
	latest, err := s.jobMgr.GetLatestJobForDream(r.Context(), uid, dreamID)
	if err != nil {
		if errors.Is(err, jobs.ErrJobNotFound) {
			writeError(w, http.StatusNotFound, "job_not_found", "No processing job for dream")
			return
		}
		writeError(w, http.StatusInternalServerError, "db_error", "Could not load job")
		return
	}
	job, err := s.jobMgr.RetryFailedSteps(r.Context(), uid, latest.ID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "retry_error", "Could not retry failed step")
		return
	}
	writeJSON(w, http.StatusAccepted, job)
}

func (s *Server) handleJobEvents(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	jobID := chi.URLParam(r, "jobId")
	job, err := s.jobMgr.GetJob(r.Context(), uid, jobID)
	if err != nil {
		writeError(w, http.StatusNotFound, "job_not_found", "Job not found")
		return
	}

	flusher, ok := w.(http.Flusher)
	if !ok {
		writeError(w, http.StatusInternalServerError, "sse_unsupported", "Streaming not supported")
		return
	}

	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")
	w.Header().Set("X-Accel-Buffering", "no")

	sendEvent := func(ev jobs.Event) {
		b, _ := json.Marshal(ev)
		_, _ = fmt.Fprintf(w, "event: progress\ndata: %s\n\n", b)
		flusher.Flush()
	}

	// Subscribe BEFORE sending snapshot so no transition is missed.
	ch, cancel := s.jobMgr.Subscribe(jobID)
	defer cancel()

	sendEvent(jobs.Event{
		JobID:    job.ID,
		DreamID:  job.DreamID,
		Kind:     job.Kind,
		Stage:    job.Stage,
		Progress: job.Progress,
		Status:   job.Status,
		Steps:    job.Steps,
		Error:    job.LastError,
		Dream:    job.Dream,
	})
	if job.Status == "done" || job.Status == "failed" {
		return
	}

	heartbeat := time.NewTicker(15 * time.Second)
	defer heartbeat.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-heartbeat.C:
			_, _ = fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		case ev := <-ch:
			sendEvent(ev)
			if ev.Status == "done" || ev.Status == "failed" {
				return
			}
		}
	}
}

func (s *Server) handleGetCover(w http.ResponseWriter, r *http.Request) {
	uid := userIDFromContext(r.Context())
	coverID := chi.URLParam(r, "coverId")
	cover, err := s.dreamStore.GetCover(r.Context(), uid, coverID)
	if err != nil {
		writeError(w, http.StatusNotFound, "cover_not_found", "Cover not found")
		return
	}

	path := cover.FilePath
	etag := cover.ETag
	if r.URL.Query().Get("size") == "thumb" && cover.ThumbPath != "" {
		path = cover.ThumbPath
		etag = strings.TrimSuffix(etag, `"`) + `-thumb"`
	}

	if inm := r.Header.Get("If-None-Match"); inm != "" && inm == etag {
		w.WriteHeader(http.StatusNotModified)
		return
	}

	data, err := os.ReadFile(path)
	if err != nil {
		writeError(w, http.StatusNotFound, "cover_missing", "Cover file missing")
		return
	}
	w.Header().Set("Content-Type", cover.ContentType)
	w.Header().Set("ETag", etag)
	w.Header().Set("Cache-Control", "private, max-age=31536000, immutable")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

// --- Middleware & helpers ---

func (s *Server) authMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw := strings.TrimSpace(r.Header.Get("Authorization"))
		token := ""
		if strings.HasPrefix(strings.ToLower(raw), "bearer ") {
			token = strings.TrimSpace(raw[7:])
		}
		if token == "" {
			writeError(w, http.StatusUnauthorized, "unauthorized", "Missing bearer token")
			return
		}
		claims, err := s.authSvc.ParseAccessToken(token)
		if err != nil {
			writeError(w, http.StatusUnauthorized, "invalid_token", "Invalid or expired access token")
			return
		}
		ctx := context.WithValue(r.Context(), userIDKey, claims.UserID)
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

func userIDFromContext(ctx context.Context) string {
	v, _ := ctx.Value(userIDKey).(string)
	return v
}

func (s *Server) corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", s.cfg.CORSOrigin)
		w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, Idempotency-Key, Accept")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PATCH, PUT, DELETE, OPTIONS")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) rateLimitMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !s.limiter.allow(r.RemoteAddr) {
			writeError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests, try again shortly")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func (s *Server) lookupIdempotency(ctx context.Context, userID, key string) (int, string, bool) {
	var code int
	var body string
	err := s.dbStore.DB.QueryRowContext(ctx,
		`SELECT status_code, response_body FROM idempotency_keys WHERE user_id = ? AND idem_key = ?`,
		userID, key,
	).Scan(&code, &body)
	if err != nil {
		return 0, "", false
	}
	return code, body, true
}

func (s *Server) saveIdempotency(ctx context.Context, userID, key, endpoint string, code int, payload any) {
	b, err := json.Marshal(payload)
	if err != nil {
		return
	}
	_ = s.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx,
			`INSERT OR REPLACE INTO idempotency_keys(user_id, idem_key, endpoint, status_code, response_body, created_at)
			 VALUES (?, ?, ?, ?, ?, ?)`,
			userID, key, endpoint, code, string(b), time.Now().UTC().Format(time.RFC3339),
		)
		return err
	})
}

func decodeJSON(r *http.Request, dst any, maxBytes int64) error {
	var reader io.Reader = io.LimitReader(r.Body, maxBytes)
	if strings.EqualFold(r.Header.Get("Content-Encoding"), "gzip") {
		gz, err := gzip.NewReader(reader)
		if err != nil {
			return err
		}
		defer gz.Close()
		reader = io.LimitReader(gz, maxBytes)
	}
	dec := json.NewDecoder(reader)
	return dec.Decode(dst)
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func writeError(w http.ResponseWriter, status int, code, message string) {
	writeJSON(w, status, map[string]string{
		"code":  code,
		"error": message,
	})
}

// gzipMiddleware compresses JSON responses when client supports gzip, skipping SSE and binary images.
func gzipMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") ||
			strings.HasSuffix(r.URL.Path, "/events") ||
			strings.Contains(r.URL.Path, "/covers/") {
			next.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Content-Encoding", "gzip")
		w.Header().Add("Vary", "Accept-Encoding")
		gz := gzip.NewWriter(w)
		defer gz.Close()
		next.ServeHTTP(&gzipResponseWriter{ResponseWriter: w, gz: gz}, r)
	})
}

type gzipResponseWriter struct {
	http.ResponseWriter
	gz *gzip.Writer
}

func (g *gzipResponseWriter) Write(b []byte) (int, error) {
	return g.gz.Write(b)
}

type rateLimiter struct {
	mu     sync.Mutex
	limit  int
	window time.Duration
	hits   map[string][]time.Time
}

func newRateLimiter(limit int, window time.Duration) *rateLimiter {
	return &rateLimiter{limit: limit, window: window, hits: map[string][]time.Time{}}
}

func (l *rateLimiter) allow(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	cutoff := now.Add(-l.window)
	prev := l.hits[key]
	kept := prev[:0]
	for _, t := range prev {
		if t.After(cutoff) {
			kept = append(kept, t)
		}
	}
	if len(kept) >= l.limit {
		l.hits[key] = kept
		return false
	}
	l.hits[key] = append(kept, now)
	return true
}
