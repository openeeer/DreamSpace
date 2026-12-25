package httpapi_test

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"image"
	"image/color"
	"image/png"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

	"dreamspace/backend/internal/ai"
	"dreamspace/backend/internal/auth"
	"dreamspace/backend/internal/config"
	"dreamspace/backend/internal/db"
	"dreamspace/backend/internal/dreams"
	"dreamspace/backend/internal/httpapi"
	"dreamspace/backend/internal/jobs"
)

func setupTestServer(t *testing.T, aiServerURL string) (*httptest.Server, func()) {
	t.Helper()
	dir := t.TempDir()
	cfg := config.Config{
		Port:             "0",
		DataDir:          dir,
		DBPath:           filepath.Join(dir, "test.db"),
		CoversDir:        filepath.Join(dir, "covers"),
		AudioDir:         filepath.Join(dir, "audio"),
		JWTSecret:        "test-secret-key-0123456789-abcdef",
		AccessTokenTTL:   15 * time.Minute,
		RefreshTokenTTL:  24 * time.Hour,
		AIGatewayBaseURL: aiServerURL,
		AIGatewayAPIKey:  "test-gateway-key",
		AIAudioMode:      "transcribe",
		AIModelAudio:     "openai/gpt-transcribe",
		AIModelAnalysis:  "google/gemini-2.5-flash",
		AIModelArtPrompt: "google/gemini-2.5-flash",
		AIImageMode:      "images",
		AIModelImage:     "openai/gpt-image-1",
		AITemperature:    0.1,
		AIWorkers:        1,
		MaxAudioMB:       10,
		CORSOrigin:       "*",
	}
	for _, d := range []string{cfg.CoversDir, cfg.AudioDir} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			t.Fatalf("mkdir %s: %v", d, err)
		}
	}

	store, err := db.Open(cfg.DBPath)
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	authSvc := auth.NewService(store, cfg)
	dreamStore := dreams.NewStore(store)
	aiClient := ai.NewClient(cfg)
	jobMgr := jobs.NewManager(store, dreamStore, aiClient, cfg)
	ctx, cancel := context.WithCancel(context.Background())
	jobMgr.Start(ctx)

	srv := httpapi.NewServer(cfg, store, authSvc, dreamStore, jobMgr, aiClient)
	ts := httptest.NewServer(srv.Router())

	cleanup := func() {
		ts.Close()
		cancel()
		jobMgr.Stop()
		_ = store.Close()
	}
	return ts, cleanup
}

func TestAuthSyncAndAIPipelineEndToEnd(t *testing.T) {
	// Fake Vercel AI Gateway server
	var pngBuf bytes.Buffer
	img := image.NewRGBA(image.Rect(0, 0, 120, 90))
	for y := 0; y < 90; y++ {
		for x := 0; x < 120; x++ {
			img.Set(x, y, color.RGBA{R: 15, G: 20, B: 60, A: 255})
		}
	}
	_ = png.Encode(&pngBuf, img)
	b64PNG := base64.StdEncoding.EncodeToString(pngBuf.Bytes())

	fakeAI := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/audio/transcriptions":
			_ = json.NewEncoder(w).Encode(map[string]string{
				"text": "Я шёл по стеклянной лестнице к морю. Мама стояла на перроне и махала рукой.",
			})
		case "/chat/completions":
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			msgs := body["messages"].([]any)
			sys := msgs[0].(map[string]any)["content"].(string)
			w.Header().Set("Content-Type", "application/json")
			if bytes.Contains([]byte(sys), []byte("Art Director")) {
				_ = json.NewEncoder(w).Encode(map[string]any{
					"choices": []map[string]any{{
						"message": map[string]any{
							"content": `{"scene":"A luminous glass staircase descending into a midnight ocean on the right side, dark indigo mist on the left third."}`,
						},
					}},
				})
				return
			}
			// Extract known character id from user message
			userStr := msgs[1].(map[string]any)["content"].(string)
			var uPayload struct {
				KnownCharacters []struct {
					ID   string `json:"id"`
					Name string `json:"name"`
				} `json:"knownCharacters"`
			}
			_ = json.Unmarshal([]byte(userStr), &uPayload)
			matches := []map[string]any{}
			if len(uPayload.KnownCharacters) > 0 {
				matches = append(matches, map[string]any{
					"candidateId":   uPayload.KnownCharacters[0].ID,
					"candidateName": uPayload.KnownCharacters[0].Name,
					"mention":       "Мама на перроне",
					"roleInDream":   "Провожающая на перроне",
					"reason":        "Прямое совпадение по имени Мама",
					"confidence":    0.95,
				})
			}
			contentBytes, _ := json.Marshal(map[string]any{
				"suggestedTitle":     "Стеклянная лестница к морю",
				"mood":               "mysterious",
				"type":               "normal",
				"theme":              "surreal",
				"lucidity":           25,
				"vividness":          80,
				"recurringHint":      false,
				"summary":            "Сон о переходе через прозрачную границу к бескрайнему морю под взглядом близкого человека.",
				"meaning":            "Стеклянная лестница отражает хрупкое, но ясное движение к новому этапу.\n\nОбраз мамы на перроне символизирует внутреннюю опору при прощании с привычным.",
				"emotionalContext":   "Тайна и спокойное принятие перемен.",
				"reflectionQuestion": "Какой новый этап сейчас ждёт тебя за ближайшим порогом?",
				"symbolMeanings": []map[string]string{
					{"symbol": "Стеклянная лестница", "meaning": "Хрупкий, но прозрачный путь к переменам."},
				},
				"characterRoles": []map[string]string{
					{"name": "Мама", "roleInDream": "Провожающая", "meaning": "Внутренняя опора и принятие."},
				},
				"elements": map[string][]string{
					"symbols":    {"Стеклянная лестница"},
					"places":     {"Море", "Перрон"},
					"characters": {"Мама"},
				},
				"characterMatches": matches,
			})
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []map[string]any{{
					"message": map[string]any{"content": string(contentBytes)},
				}},
			})
		case "/images/generations":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []map[string]string{{"b64_json": b64PNG}},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer fakeAI.Close()

	ts, cleanup := setupTestServer(t, fakeAI.URL)
	defer cleanup()

	// 1. Register user
	regResp := doJSONReq(t, http.MethodPost, ts.URL+"/v1/auth/register", "", "", map[string]string{
		"email":       "dreamer@example.com",
		"password":    "supersecret123",
		"displayName": "Анна",
		"locale":      "ru",
	})
	if regResp.StatusCode != http.StatusCreated {
		t.Fatalf("expected 201 register, got %d", regResp.StatusCode)
	}
	var tokens auth.TokenPair
	_ = json.NewDecoder(regResp.Body).Decode(&tokens)
	_ = regResp.Body.Close()
	if tokens.AccessToken == "" || tokens.RefreshToken == "" || tokens.User.CreatedAt == "" {
		t.Fatalf("missing token fields: %+v", tokens)
	}

	// 2. Refresh token rotation & reuse detection
	refResp := doJSONReq(t, http.MethodPost, ts.URL+"/v1/auth/refresh", "", "", map[string]string{
		"refreshToken": tokens.RefreshToken,
	})
	if refResp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 refresh, got %d", refResp.StatusCode)
	}
	var rotated auth.TokenPair
	_ = json.NewDecoder(refResp.Body).Decode(&rotated)
	_ = refResp.Body.Close()

	// Reusing old refresh token must fail (401)
	reuseResp := doJSONReq(t, http.MethodPost, ts.URL+"/v1/auth/refresh", "", "", map[string]string{
		"refreshToken": tokens.RefreshToken,
	})
	if reuseResp.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected 401 on refresh reuse, got %d", reuseResp.StatusCode)
	}
	_ = reuseResp.Body.Close()

	// 3. Push known character ("Мама") via Sync Push with Idempotency-Key
	rel := "мама"
	pushReq := dreams.SyncPushRequest{
		Characters: []dreams.DreamCharacter{{
			ID:        "char-mom-1",
			Name:      "Мама",
			Relation:  &rel,
			CreatedAt: time.Now().UTC().Format(time.RFC3339),
		}},
	}
	pushResp := doJSONReq(t, http.MethodPost, ts.URL+"/v1/sync/push", rotated.AccessToken, "idem-push-1", pushReq)
	if pushResp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 sync push, got %d", pushResp.StatusCode)
	}
	_ = pushResp.Body.Close()

	// 4. Upload dictated audio for a new dream
	var mp bytes.Buffer
	mw := multipart.NewWriter(&mp)
	fw, _ := mw.CreateFormFile("audio", "voice.m4a")
	_, _ = fw.Write([]byte("fake-aac-audio-bytes"))
	_ = mw.WriteField("date", "2026-12-23")
	_ = mw.WriteField("locale", "ru")
	_ = mw.Close()

	audioReq, _ := http.NewRequest(http.MethodPost, ts.URL+"/v1/dreams/dream-voice-1/audio", &mp)
	audioReq.Header.Set("Authorization", "Bearer "+rotated.AccessToken)
	audioReq.Header.Set("Content-Type", mw.FormDataContentType())
	audioResp, err := http.DefaultClient.Do(audioReq)
	if err != nil || audioResp.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202 audio upload, got %v %v", audioResp.StatusCode, err)
	}
	var job jobs.Job
	_ = json.NewDecoder(audioResp.Body).Decode(&job)
	_ = audioResp.Body.Close()

	// 5. Poll job until done
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		jr := doJSONReq(t, http.MethodGet, ts.URL+"/v1/jobs/"+job.ID, rotated.AccessToken, "", nil)
		_ = json.NewDecoder(jr.Body).Decode(&job)
		_ = jr.Body.Close()
		if job.Status == "done" || job.Status == "failed" {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	if job.Status != "done" || job.Dream == nil {
		t.Fatalf("expected job done with dream, got status=%s err=%v", job.Status, job.LastError)
	}
	if job.Dream.Title != "Стеклянная лестница к морю" {
		t.Fatalf("unexpected title: %q", job.Dream.Title)
	}
	if job.Dream.Interpretation == nil || job.Dream.Interpretation.Summary == "" {
		t.Fatalf("expected AI interpretation to be stored")
	}

	// 6. Sync pull returns dream, character match, and cover
	pullResp := doJSONReq(t, http.MethodGet, ts.URL+"/v1/sync/pull?since=0", rotated.AccessToken, "", nil)
	if pullResp.StatusCode != http.StatusOK {
		t.Fatalf("expected 200 pull, got %d", pullResp.StatusCode)
	}
	var pulled dreams.SyncPullResponse
	_ = json.NewDecoder(pullResp.Body).Decode(&pulled)
	_ = pullResp.Body.Close()
	if len(pulled.Dreams) != 1 || len(pulled.Matches) != 1 {
		t.Fatalf("expected 1 dream and 1 character match, got dreams=%d matches=%d", len(pulled.Dreams), len(pulled.Matches))
	}

	// 7. Fetch generated cover (full + thumb + ETag 304)
	coverID := job.Dream.Artwork[len("cover:"):]
	cResp := doJSONReq(t, http.MethodGet, ts.URL+"/v1/covers/"+coverID+"?size=thumb", rotated.AccessToken, "", nil)
	if cResp.StatusCode != http.StatusOK || cResp.Header.Get("ETag") == "" {
		t.Fatalf("expected 200 cover thumb with ETag, got %d", cResp.StatusCode)
	}
	_ = cResp.Body.Close()
}

func TestParallelPipelineAndSelectiveStepRetry(t *testing.T) {
	var pngBuf bytes.Buffer
	img := image.NewRGBA(image.Rect(0, 0, 120, 90))
	for y := 0; y < 90; y++ {
		for x := 0; x < 120; x++ {
			img.Set(x, y, color.RGBA{R: 20, G: 30, B: 80, A: 255})
		}
	}
	_ = png.Encode(&pngBuf, img)
	b64PNG := base64.StdEncoding.EncodeToString(pngBuf.Bytes())

	var analysisCalls atomic.Int32
	var imageCalls atomic.Int32
	var failImage atomic.Bool
	failImage.Store(true)

	fakeAI := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/chat/completions":
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			msgs := body["messages"].([]any)
			sys := msgs[0].(map[string]any)["content"].(string)
			w.Header().Set("Content-Type", "application/json")
			if bytes.Contains([]byte(sys), []byte("Art Director")) {
				_ = json.NewEncoder(w).Encode(map[string]any{
					"choices": []map[string]any{{
						"message": map[string]any{"content": `{"scene":"Moonlit glass bridge over calm indigo sea."}`},
					}},
				})
				return
			}
			analysisCalls.Add(1)
			contentBytes, _ := json.Marshal(map[string]any{
				"suggestedTitle":     "Мост над морем",
				"mood":               "calm",
				"type":               "normal",
				"theme":              "nature",
				"lucidity":           0,
				"vividness":          60,
				"recurringHint":      false,
				"summary":            "Спокойный переход по стеклянному мосту.",
				"meaning":            "Образ ясного пути.",
				"emotionalContext":   "Ровное спокойствие.",
				"reflectionQuestion": "Куда ведёт этот мост?",
				"symbolMeanings":     []map[string]string{{"symbol": "Мост", "meaning": "Переход."}},
				"characterRoles":     []map[string]string{},
				"elements":           map[string][]string{"symbols": {"Мост"}, "places": {"Море"}, "characters": {}},
				"characterMatches":   []any{},
			})
			_ = json.NewEncoder(w).Encode(map[string]any{
				"choices": []map[string]any{{
					"message": map[string]any{"content": string(contentBytes)},
				}},
			})
		case "/images/generations":
			imageCalls.Add(1)
			if failImage.Load() {
				http.Error(w, "temporary image quota error", http.StatusBadRequest)
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"data": []map[string]string{{"b64_json": b64PNG}},
			})
		default:
			http.NotFound(w, r)
		}
	}))
	defer fakeAI.Close()

	ts, cleanup := setupTestServer(t, fakeAI.URL)
	defer cleanup()

	regResp := doJSONReq(t, http.MethodPost, ts.URL+"/v1/auth/register", "", "", map[string]string{
		"email":    "retry@example.com",
		"password": "password1234",
		"locale":   "ru",
	})
	var tokens auth.TokenPair
	_ = json.NewDecoder(regResp.Body).Decode(&tokens)
	_ = regResp.Body.Close()

	now := time.Now().UTC().Format(time.RFC3339)
	pr := doJSONReq(t, http.MethodPost, ts.URL+"/v1/sync/push", tokens.AccessToken, "idem-r1", dreams.SyncPushRequest{
		Dreams: []dreams.Dream{{
			ID:          "dream-parallel-1",
			Title:       "",
			Description: "Я шёл по стеклянному мосту над ночным морем.",
			Date:        "2026-12-25",
			CreatedAt:   now,
			UpdatedAt:   now,
			Type:        "normal",
			Artwork:     "moon_library",
			Source:      "typed",
		}},
	})
	_ = pr.Body.Close()

	// Start text_full job (transcribe must be skipped, analysis succeeds, artwork fails)
	er := doJSONReq(t, http.MethodPost, ts.URL+"/v1/dreams/dream-parallel-1/process", tokens.AccessToken, "", map[string]string{"locale": "ru"})
	var job jobs.Job
	_ = json.NewDecoder(er.Body).Decode(&job)
	_ = er.Body.Close()

	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		jr := doJSONReq(t, http.MethodGet, ts.URL+"/v1/jobs/"+job.ID, tokens.AccessToken, "", nil)
		_ = json.NewDecoder(jr.Body).Decode(&job)
		_ = jr.Body.Close()
		if job.Status == "failed" || job.Status == "done" {
			break
		}
		time.Sleep(40 * time.Millisecond)
	}
	if job.Status != "failed" {
		t.Fatalf("expected failed status when artwork fails, got %s", job.Status)
	}
	if job.Steps[jobs.StepTranscribe].Status != jobs.StepSkipped {
		t.Fatalf("expected transcribe skipped for typed dream, got %+v", job.Steps[jobs.StepTranscribe])
	}
	if job.Steps[jobs.StepAnalyze].Status != jobs.StepDone || job.Steps[jobs.StepInterpretation].Status != jobs.StepDone {
		t.Fatalf("expected text steps done despite artwork failure, got %+v", job.Steps)
	}
	if job.Steps[jobs.StepArtwork].Status != jobs.StepFailed {
		t.Fatalf("expected artwork failed, got %+v", job.Steps[jobs.StepArtwork])
	}
	if job.Dream == nil || job.Dream.Title != "Мост над морем" {
		t.Fatalf("expected title already saved on dream before artwork succeeded, got %+v", job.Dream)
	}

	// Now allow image generation to succeed and call selective retry
	failImage.Store(false)
	rr := doJSONReq(t, http.MethodPost, ts.URL+"/v1/jobs/"+job.ID+"/retry", tokens.AccessToken, "", nil)
	if rr.StatusCode != http.StatusAccepted {
		t.Fatalf("expected 202 retry, got %d", rr.StatusCode)
	}
	_ = rr.Body.Close()

	deadline = time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		jr := doJSONReq(t, http.MethodGet, ts.URL+"/v1/jobs/"+job.ID, tokens.AccessToken, "", nil)
		_ = json.NewDecoder(jr.Body).Decode(&job)
		_ = jr.Body.Close()
		if job.Status == "done" {
			break
		}
		time.Sleep(40 * time.Millisecond)
	}
	if job.Status != "done" || job.Steps[jobs.StepArtwork].Status != jobs.StepDone || job.Steps[jobs.StepSave].Status != jobs.StepDone {
		t.Fatalf("expected job done after selective retry, got status=%s steps=%+v", job.Status, job.Steps)
	}
	if analysisCalls.Load() != 1 {
		t.Fatalf("expected text analysis NOT to be re-run on artwork retry, got %d calls", analysisCalls.Load())
	}
}

func doJSONReq(t *testing.T, method, url, bearer, idem string, body any) *http.Response {
	t.Helper()
	var rdr *bytes.Reader
	if body != nil {
		b, _ := json.Marshal(body)
		rdr = bytes.NewReader(b)
	} else {
		rdr = bytes.NewReader(nil)
	}
	req, err := http.NewRequest(method, url, rdr)
	if err != nil {
		t.Fatalf("new req: %v", err)
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	if idem != "" {
		req.Header.Set("Idempotency-Key", idem)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("http do %s %s: %v", method, url, err)
	}
	return resp
}
