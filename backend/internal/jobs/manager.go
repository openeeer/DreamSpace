package jobs

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"log"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"dreamspace/backend/internal/ai"
	"dreamspace/backend/internal/config"
	"dreamspace/backend/internal/db"
	"dreamspace/backend/internal/dreams"

	"github.com/google/uuid"
)

var ErrJobNotFound = errors.New("job not found")

type Job struct {
	ID          string          `json:"id"`
	UserID      string          `json:"-"`
	DreamID     string          `json:"dreamId"`
	Kind        string          `json:"kind"` // audio_full | text_full
	Stage       string          `json:"stage"`
	Progress    float64         `json:"progress"`
	Status      string          `json:"status"` // queued | running | done | failed
	AudioPath   *string         `json:"-"`
	AudioMime   *string         `json:"-"`
	Locale      string          `json:"locale"`
	Attempts    int             `json:"attempts"`
	MaxAttempts int             `json:"maxAttempts"`
	LastError   *string         `json:"error,omitempty"`
	Dream       *dreams.Dream   `json:"dream,omitempty"`
	CreatedAt   string          `json:"createdAt"`
	UpdatedAt   string          `json:"updatedAt"`
}

type Event struct {
	JobID    string        `json:"jobId"`
	DreamID  string        `json:"dreamId"`
	Stage    string        `json:"stage"`
	Progress float64       `json:"progress"`
	Status   string        `json:"status"`
	Error    *string       `json:"error,omitempty"`
	Dream    *dreams.Dream `json:"dream,omitempty"`
}

type Manager struct {
	dbStore    *db.Store
	dreamStore *dreams.Store
	aiClient   *ai.Client
	cfg        config.Config

	notify chan struct{}
	stopCh chan struct{}
	wg     sync.WaitGroup

	subMu sync.RWMutex
	subs  map[string]map[chan Event]struct{}
}

func NewManager(dbStore *db.Store, dreamStore *dreams.Store, aiClient *ai.Client, cfg config.Config) *Manager {
	return &Manager{
		dbStore:    dbStore,
		dreamStore: dreamStore,
		aiClient:   aiClient,
		cfg:        cfg,
		notify:     make(chan struct{}, 64),
		stopCh:     make(chan struct{}),
		subs:       map[string]map[chan Event]struct{}{},
	}
}

func (m *Manager) Start(ctx context.Context) {
	// Recover any jobs interrupted by a server restart.
	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET status = 'queued', updated_at = ? WHERE status = 'running'`,
			time.Now().UTC().Format(time.RFC3339),
		)
		return err
	})

	for i := 0; i < m.cfg.AIWorkers; i++ {
		m.wg.Add(1)
		go m.workerLoop(ctx)
	}
	m.signal()
}

func (m *Manager) Stop() {
	close(m.stopCh)
	m.wg.Wait()
}

func (m *Manager) EnqueueTextJob(ctx context.Context, userID, dreamID, locale string) (Job, error) {
	return m.enqueue(ctx, userID, dreamID, "text_full", "", "", locale)
}

func (m *Manager) EnqueueAudioJob(ctx context.Context, userID, dreamID, audioPath, audioMime, locale string) (Job, error) {
	return m.enqueue(ctx, userID, dreamID, "audio_full", audioPath, audioMime, locale)
}

func (m *Manager) enqueue(ctx context.Context, userID, dreamID, kind, audioPath, audioMime, locale string) (Job, error) {
	if locale != "en" {
		locale = "ru"
	}
	now := time.Now().UTC().Format(time.RFC3339)
	initialStage := "analyze"
	if kind == "audio_full" {
		initialStage = "transcribe"
	}

	var job Job
	err := m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		// Deduplicate active job for the same dream so weak-network retries don't double-charge AI.
		row := tx.QueryRowContext(ctx,
			`SELECT id, user_id, dream_id, kind, stage, progress, status, audio_path, audio_mime,
			        locale, attempts, max_attempts, last_error, created_at, updated_at
			 FROM ai_jobs WHERE user_id = ? AND dream_id = ? AND status IN ('queued', 'running')
			 ORDER BY created_at DESC LIMIT 1`,
			userID, dreamID,
		)
		if existing, err := scanJob(row); err == nil {
			job = existing
			return nil
		}

		job = Job{
			ID:          uuid.NewString(),
			UserID:      userID,
			DreamID:     dreamID,
			Kind:        kind,
			Stage:       initialStage,
			Progress:    0,
			Status:      "queued",
			Locale:      locale,
			Attempts:    0,
			MaxAttempts: 3,
			CreatedAt:   now,
			UpdatedAt:   now,
		}
		var ap, am sql.NullString
		if audioPath != "" {
			ap = sql.NullString{String: audioPath, Valid: true}
			job.AudioPath = &audioPath
		}
		if audioMime != "" {
			am = sql.NullString{String: audioMime, Valid: true}
			job.AudioMime = &audioMime
		}
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO ai_jobs(id, user_id, dream_id, kind, stage, progress, status, audio_path, audio_mime, locale, attempts, max_attempts, created_at, updated_at)
			 VALUES (?, ?, ?, ?, ?, 0, 'queued', ?, ?, ?, 0, 3, ?, ?)`,
			job.ID, job.UserID, job.DreamID, job.Kind, job.Stage, ap, am, job.Locale, now, now,
		); err != nil {
			return err
		}
		return nil
	})
	if err != nil {
		return Job{}, err
	}
	_ = m.dreamStore.SetDreamStatus(ctx, userID, dreamID, "queued")
	m.signal()
	return job, nil
}

func (m *Manager) GetJob(ctx context.Context, userID, jobID string) (Job, error) {
	row := m.dbStore.DB.QueryRowContext(ctx,
		`SELECT id, user_id, dream_id, kind, stage, progress, status, audio_path, audio_mime,
		        locale, attempts, max_attempts, last_error, created_at, updated_at
		 FROM ai_jobs WHERE id = ? AND user_id = ?`,
		jobID, userID,
	)
	j, err := scanJob(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Job{}, ErrJobNotFound
	}
	if err != nil {
		return Job{}, err
	}
	if j.Status == "done" {
		if d, err := m.dreamStore.GetDream(ctx, userID, j.DreamID); err == nil {
			j.Dream = &d
		}
	}
	return j, nil
}

func (m *Manager) Subscribe(jobID string) (<-chan Event, func()) {
	ch := make(chan Event, 16)
	m.subMu.Lock()
	if m.subs[jobID] == nil {
		m.subs[jobID] = map[chan Event]struct{}{}
	}
	m.subs[jobID][ch] = struct{}{}
	m.subMu.Unlock()

	cancel := func() {
		m.subMu.Lock()
		if set, ok := m.subs[jobID]; ok {
			delete(set, ch)
			if len(set) == 0 {
				delete(m.subs, jobID)
			}
		}
		m.subMu.Unlock()
	}
	return ch, cancel
}

func (m *Manager) publish(ev Event) {
	m.subMu.RLock()
	set := m.subs[ev.JobID]
	for ch := range set {
		select {
		case ch <- ev:
		default:
		}
	}
	m.subMu.RUnlock()
}

func (m *Manager) signal() {
	select {
	case m.notify <- struct{}{}:
	default:
	}
}

func (m *Manager) workerLoop(ctx context.Context) {
	defer m.wg.Done()
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()

	for {
		job, ok := m.claimNext(ctx)
		if ok {
			m.execute(ctx, job)
			continue
		}
		select {
		case <-m.stopCh:
			return
		case <-ctx.Done():
			return
		case <-m.notify:
		case <-ticker.C:
		}
	}
}

func (m *Manager) claimNext(ctx context.Context) (Job, bool) {
	var claimed Job
	var found bool
	now := time.Now().UTC().Format(time.RFC3339)

	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		row := tx.QueryRowContext(ctx,
			`SELECT id, user_id, dream_id, kind, stage, progress, status, audio_path, audio_mime,
			        locale, attempts, max_attempts, last_error, created_at, updated_at
			 FROM ai_jobs WHERE status = 'queued' ORDER BY created_at ASC LIMIT 1`,
		)
		j, err := scanJob(row)
		if err != nil {
			return nil
		}
		if _, err := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET status = 'running', attempts = attempts + 1, updated_at = ? WHERE id = ?`,
			now, j.ID,
		); err != nil {
			return err
		}
		j.Status = "running"
		j.Attempts++
		j.UpdatedAt = now
		claimed = j
		found = true
		return nil
	})
	return claimed, found
}

func (m *Manager) execute(ctx context.Context, job Job) {
	_ = m.dreamStore.SetDreamStatus(ctx, job.UserID, job.DreamID, "running")

	report := func(stage string, progress float64) {
		m.updateProgress(ctx, job.ID, stage, progress)
		m.publish(Event{
			JobID:    job.ID,
			DreamID:  job.DreamID,
			Stage:    stage,
			Progress: progress,
			Status:   "running",
		})
	}

	fail := func(err error) {
		msg := err.Error()
		log.Printf("ai job %s (dream %s) failed: %v", job.ID, job.DreamID, err)
		shouldRetry := job.Attempts < job.MaxAttempts && !errors.Is(err, ai.ErrAINotConfigured) && !errors.Is(err, dreams.ErrNotFound)
		nextStatus := "failed"
		if shouldRetry {
			nextStatus = "queued"
		}
		_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
			_, e := tx.ExecContext(ctx,
				`UPDATE ai_jobs SET status = ?, last_error = ?, updated_at = ? WHERE id = ?`,
				nextStatus, msg, time.Now().UTC().Format(time.RFC3339), job.ID,
			)
			return e
		})
		if !shouldRetry {
			_ = m.dreamStore.SetDreamStatus(ctx, job.UserID, job.DreamID, "failed")
			m.publish(Event{
				JobID:    job.ID,
				DreamID:  job.DreamID,
				Stage:    job.Stage,
				Progress: 0,
				Status:   "failed",
				Error:    &msg,
			})
		}
	}

	// Stage 1: Transcribe audio (for dictated dreams)
	var transcriptPtr *string
	if job.Kind == "audio_full" && job.AudioPath != nil && *job.AudioPath != "" {
		report("transcribe", 0.2)
		audioBytes, err := os.ReadFile(*job.AudioPath)
		if err != nil {
			fail(err)
			return
		}
		mime := "audio/mp4"
		if job.AudioMime != nil && *job.AudioMime != "" {
			mime = *job.AudioMime
		}
		transcript, err := m.aiClient.Transcribe(ctx, audioBytes, filepath.Base(*job.AudioPath), mime, job.Locale)
		if err != nil {
			fail(err)
			return
		}
		if strings.TrimSpace(transcript) == "" {
			fail(errors.New("empty audio transcription"))
			return
		}
		if err := m.dreamStore.UpdateDreamTranscript(ctx, job.UserID, job.DreamID, transcript); err != nil {
			fail(err)
			return
		}
		transcriptPtr = &transcript
		// Remove temporary audio file after successful transcription for privacy.
		_ = os.Remove(*job.AudioPath)
		report("transcribe", 1.0)
	} else {
		report("transcribe", 1.0)
	}

	// Reload fresh dream (dreamer may have edited lucidity/title mid-flight)
	dream, err := m.dreamStore.GetDream(ctx, job.UserID, job.DreamID)
	if err != nil {
		fail(err)
		return
	}
	if strings.TrimSpace(dream.Description) == "" {
		fail(errors.New("dream description is empty"))
		return
	}

	// Stage 2 & 3: Deterministic full analysis + character distribution
	report("analyze", 0.25)
	knownChars, err := m.dreamStore.ListCharacters(ctx, job.UserID)
	if err != nil {
		fail(err)
		return
	}
	analysis, err := m.aiClient.AnalyzeDream(ctx, dream, knownChars, job.Locale)
	if err != nil {
		fail(err)
		return
	}
	analysis.Transcript = transcriptPtr
	report("analyze", 1.0)
	report("characters", 0.6)
	report("characters", 1.0)

	// Stage 4: Generate cover in DreamSpace style (graceful fallback if image model fails)
	report("artwork", 0.25)
	if cover, err := m.aiClient.GenerateDreamCover(ctx, dream, analysis); err == nil {
		if saveErr := m.dreamStore.SaveCover(ctx, job.UserID, job.DreamID, cover.CoverID, cover.FilePath, cover.ThumbPath, cover.ContentType, cover.PromptUsed, cover.ETag, cover.SizeBytes); saveErr == nil {
			artKey := cover.ArtworkKey
			analysis.Artwork = &artKey
		}
	} else {
		log.Printf("cover generation fallback for dream %s: %v", job.DreamID, err)
	}
	report("artwork", 0.9)

	updatedDream, err := m.dreamStore.ApplyAIResult(ctx, job.UserID, job.DreamID, analysis)
	if err != nil {
		fail(err)
		return
	}

	resJSON, _ := json.Marshal(updatedDream)
	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, e := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET status = 'done', stage = 'artwork', progress = 1.0, result_json = ?, last_error = NULL, updated_at = ? WHERE id = ?`,
			string(resJSON), time.Now().UTC().Format(time.RFC3339), job.ID,
		)
		return e
	})

	m.publish(Event{
		JobID:    job.ID,
		DreamID:  job.DreamID,
		Stage:    "artwork",
		Progress: 1.0,
		Status:   "done",
		Dream:    &updatedDream,
	})
}

func (m *Manager) updateProgress(ctx context.Context, jobID, stage string, progress float64) {
	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET stage = ?, progress = ?, updated_at = ? WHERE id = ?`,
			stage, progress, time.Now().UTC().Format(time.RFC3339), jobID,
		)
		return err
	})
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanJob(r rowScanner) (Job, error) {
	var j Job
	var ap, am, le sql.NullString
	if err := r.Scan(
		&j.ID, &j.UserID, &j.DreamID, &j.Kind, &j.Stage, &j.Progress, &j.Status,
		&ap, &am, &j.Locale, &j.Attempts, &j.MaxAttempts, &le, &j.CreatedAt, &j.UpdatedAt,
	); err != nil {
		return Job{}, err
	}
	if ap.Valid {
		j.AudioPath = &ap.String
	}
	if am.Valid {
		j.AudioMime = &am.String
	}
	if le.Valid {
		j.LastError = &le.String
	}
	return j, nil
}
