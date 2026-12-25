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

const (
	StepTranscribe     = "transcribe"
	StepAnalyze        = "analyze"
	StepInterpretation = "interpretation"
	StepArtwork        = "artwork"
	StepSave           = "save"
)

const (
	StepPending = "pending"
	StepRunning = "running"
	StepDone    = "done"
	StepFailed  = "failed"
	StepSkipped = "skipped"
)

type StepInfo struct {
	Status string  `json:"status"`
	Error  *string `json:"error,omitempty"`
}

type StepsMap map[string]StepInfo

func defaultSteps(kind string) StepsMap {
	transcribeStatus := StepSkipped
	if kind == "audio_full" {
		transcribeStatus = StepPending
	}
	return StepsMap{
		StepTranscribe:     {Status: transcribeStatus},
		StepAnalyze:        {Status: StepPending},
		StepInterpretation: {Status: StepPending},
		StepArtwork:        {Status: StepPending},
		StepSave:           {Status: StepPending},
	}
}

func parseSteps(raw, kind string) StepsMap {
	base := defaultSteps(kind)
	if strings.TrimSpace(raw) == "" || raw == "{}" {
		return base
	}
	var parsed StepsMap
	if err := json.Unmarshal([]byte(raw), &parsed); err != nil {
		return base
	}
	for k, v := range parsed {
		if v.Status != "" {
			base[k] = v
		}
	}
	return base
}

func cloneSteps(src StepsMap) StepsMap {
	out := make(StepsMap, len(src))
	for k, v := range src {
		cp := v
		if v.Error != nil {
			s := *v.Error
			cp.Error = &s
		}
		out[k] = cp
	}
	return out
}

func deriveLegacyStage(steps StepsMap) (string, float64) {
	if steps[StepSave].Status == StepDone {
		return StepArtwork, 1.0
	}
	if steps[StepTranscribe].Status == StepRunning {
		return StepTranscribe, 0.5
	}
	if steps[StepAnalyze].Status == StepRunning || steps[StepInterpretation].Status == StepRunning {
		return StepAnalyze, 0.5
	}
	if steps[StepArtwork].Status == StepRunning {
		return StepArtwork, 0.5
	}
	if steps[StepSave].Status == StepRunning {
		return StepArtwork, 0.9
	}
	return StepAnalyze, 0.0
}

type Job struct {
	ID          string        `json:"id"`
	UserID      string        `json:"-"`
	DreamID     string        `json:"dreamId"`
	Kind        string        `json:"kind"` // audio_full | text_full
	Stage       string        `json:"stage"`
	Progress    float64       `json:"progress"`
	Status      string        `json:"status"` // queued | running | done | failed
	Steps       StepsMap      `json:"steps"`
	AudioPath   *string       `json:"-"`
	AudioMime   *string       `json:"-"`
	Locale      string        `json:"locale"`
	Attempts    int           `json:"attempts"`
	MaxAttempts int           `json:"maxAttempts"`
	LastError   *string       `json:"error,omitempty"`
	Dream       *dreams.Dream `json:"dream,omitempty"`
	CreatedAt   string        `json:"createdAt"`
	UpdatedAt   string        `json:"updatedAt"`
}

type Event struct {
	JobID    string        `json:"jobId"`
	DreamID  string        `json:"dreamId"`
	Kind     string        `json:"kind"`
	Stage    string        `json:"stage"`
	Progress float64       `json:"progress"`
	Status   string        `json:"status"`
	Steps    StepsMap      `json:"steps"`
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
	// Recover any jobs interrupted by a server restart; keep already-done steps intact!
	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `SELECT id, kind, steps_json FROM ai_jobs WHERE status = 'running'`)
		if err != nil {
			return err
		}
		type item struct {
			id    string
			steps StepsMap
		}
		var list []item
		for rows.Next() {
			var id, kind, raw string
			if rows.Scan(&id, &kind, &raw) == nil {
				st := parseSteps(raw, kind)
				for k, v := range st {
					if v.Status == StepRunning {
						st[k] = StepInfo{Status: StepPending}
					}
				}
				list = append(list, item{id: id, steps: st})
			}
		}
		_ = rows.Close()
		now := time.Now().UTC().Format(time.RFC3339)
		for _, it := range list {
			b, _ := json.Marshal(it.steps)
			_, _ = tx.ExecContext(ctx,
				`UPDATE ai_jobs SET status = 'queued', steps_json = ?, updated_at = ? WHERE id = ?`,
				string(b), now, it.id,
			)
		}
		return nil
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
	initialStage := StepAnalyze
	if kind == "audio_full" {
		initialStage = StepTranscribe
	}
	steps := defaultSteps(kind)
	stepsBytes, _ := json.Marshal(steps)

	var job Job
	err := m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		// Deduplicate active job for the same dream so weak-network retries don't double-charge AI.
		row := tx.QueryRowContext(ctx,
			`SELECT id, user_id, dream_id, kind, stage, progress, status, steps_json, audio_path, audio_mime,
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
			Steps:       steps,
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
			`INSERT INTO ai_jobs(id, user_id, dream_id, kind, stage, progress, status, steps_json, audio_path, audio_mime, locale, attempts, max_attempts, created_at, updated_at)
			 VALUES (?, ?, ?, ?, ?, 0, 'queued', ?, ?, ?, ?, 0, 3, ?, ?)`,
			job.ID, job.UserID, job.DreamID, job.Kind, job.Stage, string(stepsBytes), ap, am, job.Locale, now, now,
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

// RetryFailedSteps resets ONLY failed steps back to pending while keeping every
// already-completed step ("done") intact so completed work is never re-run.
func (m *Manager) RetryFailedSteps(ctx context.Context, userID, jobID string) (Job, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	var job Job
	err := m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		row := tx.QueryRowContext(ctx,
			`SELECT id, user_id, dream_id, kind, stage, progress, status, steps_json, audio_path, audio_mime,
			        locale, attempts, max_attempts, last_error, created_at, updated_at
			 FROM ai_jobs WHERE id = ? AND user_id = ?`,
			jobID, userID,
		)
		j, err := scanJob(row)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrJobNotFound
		}
		if err != nil {
			return err
		}
		if j.Status == "queued" || j.Status == "running" {
			job = j
			return nil
		}
		// Reset only non-done, non-skipped steps to pending.
		for k, v := range j.Steps {
			if v.Status == StepFailed || v.Status == StepRunning || (k == StepSave && v.Status != StepDone) {
				j.Steps[k] = StepInfo{Status: StepPending}
			}
		}
		// If interpretation failed while analyze succeeded, re-run analyze+interpretation together
		// since they come from the single structured LLM call.
		if j.Steps[StepInterpretation].Status == StepPending && j.Steps[StepAnalyze].Status != StepDone {
			j.Steps[StepAnalyze] = StepInfo{Status: StepPending}
		}
		b, _ := json.Marshal(j.Steps)
		j.Status = "queued"
		j.LastError = nil
		j.Attempts = 0
		j.UpdatedAt = now
		if _, err := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET status = 'queued', steps_json = ?, last_error = NULL, attempts = 0, updated_at = ? WHERE id = ?`,
			string(b), now, j.ID,
		); err != nil {
			return err
		}
		job = j
		return nil
	})
	if err != nil {
		return Job{}, err
	}
	_ = m.dreamStore.SetDreamStatus(ctx, userID, job.DreamID, "queued")
	m.signal()
	return job, nil
}

func (m *Manager) GetJob(ctx context.Context, userID, jobID string) (Job, error) {
	row := m.dbStore.DB.QueryRowContext(ctx,
		`SELECT id, user_id, dream_id, kind, stage, progress, status, steps_json, audio_path, audio_mime,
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
	if d, err := m.dreamStore.GetDream(ctx, userID, j.DreamID); err == nil {
		j.Dream = &d
	}
	return j, nil
}

func (m *Manager) GetLatestJobForDream(ctx context.Context, userID, dreamID string) (Job, error) {
	row := m.dbStore.DB.QueryRowContext(ctx,
		`SELECT id, user_id, dream_id, kind, stage, progress, status, steps_json, audio_path, audio_mime,
		        locale, attempts, max_attempts, last_error, created_at, updated_at
		 FROM ai_jobs WHERE user_id = ? AND dream_id = ?
		 ORDER BY created_at DESC LIMIT 1`,
		userID, dreamID,
	)
	j, err := scanJob(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Job{}, ErrJobNotFound
	}
	if err != nil {
		return Job{}, err
	}
	if d, err := m.dreamStore.GetDream(ctx, userID, j.DreamID); err == nil {
		j.Dream = &d
	}
	return j, nil
}

func (m *Manager) Subscribe(jobID string) (<-chan Event, func()) {
	ch := make(chan Event, 32)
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
			`SELECT id, user_id, dream_id, kind, stage, progress, status, steps_json, audio_path, audio_mime,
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

	var mu sync.Mutex
	steps := cloneSteps(job.Steps)

	emit := func(jobStatus string, dreamSnap *dreams.Dream, topErr *string) {
		mu.Lock()
		snapSteps := cloneSteps(steps)
		mu.Unlock()
		stage, prog := deriveLegacyStage(snapSteps)
		m.persistSteps(ctx, job.ID, jobStatus, stage, prog, snapSteps, topErr)
		m.publish(Event{
			JobID:    job.ID,
			DreamID:  job.DreamID,
			Kind:     job.Kind,
			Stage:    stage,
			Progress: prog,
			Status:   jobStatus,
			Steps:    snapSteps,
			Error:    topErr,
			Dream:    dreamSnap,
		})
	}

	setStep := func(name, status string, errMsg *string, dreamSnap *dreams.Dream) {
		mu.Lock()
		steps[name] = StepInfo{Status: status, Error: errMsg}
		mu.Unlock()
		emit("running", dreamSnap, nil)
	}

	// --- Step 1: Voice transcription (ONLY for dictated dreams, skipped if already done) ---
	if job.Kind == "audio_full" && steps[StepTranscribe].Status != StepDone {
		setStep(StepTranscribe, StepRunning, nil, nil)
		if job.AudioPath == nil || *job.AudioPath == "" {
			msg := friendlyStepError(job.Locale, StepTranscribe, errors.New("audio missing"))
			setStep(StepTranscribe, StepFailed, &msg, nil)
			m.finalizeFailure(ctx, job, steps, msg)
			return
		}
		audioBytes, err := os.ReadFile(*job.AudioPath)
		if err != nil {
			msg := friendlyStepError(job.Locale, StepTranscribe, err)
			setStep(StepTranscribe, StepFailed, &msg, nil)
			m.finalizeFailure(ctx, job, steps, msg)
			return
		}
		mime := "audio/mp4"
		if job.AudioMime != nil && *job.AudioMime != "" {
			mime = *job.AudioMime
		}
		transcript, err := m.aiClient.Transcribe(ctx, audioBytes, filepath.Base(*job.AudioPath), mime, job.Locale)
		if err != nil || strings.TrimSpace(transcript) == "" {
			if err == nil {
				err = errors.New("empty audio transcription")
			}
			log.Printf("ai job %s transcribe failed: %v", job.ID, err)
			msg := friendlyStepError(job.Locale, StepTranscribe, err)
			setStep(StepTranscribe, StepFailed, &msg, nil)
			m.finalizeFailure(ctx, job, steps, msg)
			return
		}
		if err := m.dreamStore.UpdateDreamTranscript(ctx, job.UserID, job.DreamID, transcript); err != nil {
			msg := friendlyStepError(job.Locale, StepTranscribe, err)
			setStep(StepTranscribe, StepFailed, &msg, nil)
			m.finalizeFailure(ctx, job, steps, msg)
			return
		}
		// Remove temporary audio file after successful transcription for privacy.
		_ = os.Remove(*job.AudioPath)
		snap, _ := m.dreamStore.GetDream(ctx, job.UserID, job.DreamID)
		setStep(StepTranscribe, StepDone, nil, &snap)
	}

	// Reload fresh dream text before launching parallel text + artwork workers.
	dream, err := m.dreamStore.GetDream(ctx, job.UserID, job.DreamID)
	if err != nil {
		msg := friendlyStepError(job.Locale, StepAnalyze, err)
		setStep(StepAnalyze, StepFailed, &msg, nil)
		m.finalizeFailure(ctx, job, steps, msg)
		return
	}
	if strings.TrimSpace(dream.Description) == "" {
		msg := friendlyStepError(job.Locale, StepAnalyze, errors.New("empty dream description"))
		setStep(StepAnalyze, StepFailed, &msg, nil)
		m.finalizeFailure(ctx, job, steps, msg)
		return
	}

	// --- Step 2: Parallel execution of (Text Analysis + Title/Interpretation) AND (Artwork Generation) ---
	needText := steps[StepAnalyze].Status != StepDone || steps[StepInterpretation].Status != StepDone
	needArtwork := steps[StepArtwork].Status != StepDone

	// Mark both parallel branches as running immediately so the UI shows concurrent execution.
	mu.Lock()
	if needText {
		steps[StepAnalyze] = StepInfo{Status: StepRunning}
		steps[StepInterpretation] = StepInfo{Status: StepPending}
	}
	if needArtwork {
		steps[StepArtwork] = StepInfo{Status: StepRunning}
	}
	mu.Unlock()
	if needText || needArtwork {
		emit("running", nil, nil)
	}

	var wg sync.WaitGroup
	var textErr error
	var artErr error

	// Branch A: Text analysis -> title, interpretation, elements, character distribution
	if needText {
		wg.Add(1)
		go func() {
			defer wg.Done()
			knownChars, err := m.dreamStore.ListCharacters(ctx, job.UserID)
			if err != nil {
				textErr = err
				msg := friendlyStepError(job.Locale, StepAnalyze, err)
				setStep(StepAnalyze, StepFailed, &msg, nil)
				return
			}
			analysis, err := m.aiClient.AnalyzeDream(ctx, dream, knownChars, job.Locale)
			if err != nil {
				log.Printf("ai job %s analyze failed: %v", job.ID, err)
				textErr = err
				msg := friendlyStepError(job.Locale, StepAnalyze, err)
				setStep(StepAnalyze, StepFailed, &msg, nil)
				return
			}

			// Mark analyze done and interpretation running while persisting structured results.
			mu.Lock()
			steps[StepAnalyze] = StepInfo{Status: StepDone}
			steps[StepInterpretation] = StepInfo{Status: StepRunning}
			mu.Unlock()
			emit("running", nil, nil)

			// Save title/interpretation/elements/matches immediately with status="running"
			// so the UI shows the ready title and text even if artwork is still generating!
			analysis.TargetStatus = "running"
			updated, err := m.dreamStore.ApplyAIResult(ctx, job.UserID, job.DreamID, analysis)
			if err != nil {
				log.Printf("ai job %s save analysis failed: %v", job.ID, err)
				textErr = err
				msg := friendlyStepError(job.Locale, StepInterpretation, err)
				setStep(StepInterpretation, StepFailed, &msg, nil)
				return
			}
			setStep(StepInterpretation, StepDone, nil, &updated)
		}()
	}

	// Branch B: Cover image generation directly from dream text in DreamSpace style (PARALLEL!)
	if needArtwork {
		wg.Add(1)
		go func() {
			defer wg.Done()
			cover, err := m.aiClient.GenerateDreamCover(ctx, dream, nil)
			if err != nil {
				log.Printf("ai job %s artwork failed: %v", job.ID, err)
				artErr = err
				msg := friendlyStepError(job.Locale, StepArtwork, err)
				setStep(StepArtwork, StepFailed, &msg, nil)
				return
			}
			if err := m.dreamStore.SaveCover(ctx, job.UserID, job.DreamID, cover.CoverID, cover.FilePath, cover.ThumbPath, cover.ContentType, cover.PromptUsed, cover.ETag, cover.SizeBytes); err != nil {
				artErr = err
				msg := friendlyStepError(job.Locale, StepArtwork, err)
				setStep(StepArtwork, StepFailed, &msg, nil)
				return
			}
			artKey := cover.ArtworkKey
			updated, err := m.dreamStore.ApplyAIResult(ctx, job.UserID, job.DreamID, dreams.AIProcessingResult{
				Artwork:      &artKey,
				TargetStatus: "running",
			})
			if err != nil {
				artErr = err
				msg := friendlyStepError(job.Locale, StepArtwork, err)
				setStep(StepArtwork, StepFailed, &msg, nil)
				return
			}
			setStep(StepArtwork, StepDone, nil, &updated)
		}()
	}

	wg.Wait()

	// Check if either parallel branch failed: preserve completed steps for selective retry!
	if textErr != nil || artErr != nil {
		firstErr := textErr
		failedStep := StepAnalyze
		if firstErr == nil {
			firstErr = artErr
			failedStep = StepArtwork
		}
		msg := friendlyStepError(job.Locale, failedStep, firstErr)
		m.finalizeFailure(ctx, job, steps, msg)
		return
	}

	// --- Step 3: Save & finalize ---
	setStep(StepSave, StepRunning, nil, nil)
	if err := m.dreamStore.SetDreamStatus(ctx, job.UserID, job.DreamID, "done"); err != nil {
		msg := friendlyStepError(job.Locale, StepSave, err)
		setStep(StepSave, StepFailed, &msg, nil)
		m.finalizeFailure(ctx, job, steps, msg)
		return
	}
	finalDream, _ := m.dreamStore.GetDream(ctx, job.UserID, job.DreamID)
	resJSON, _ := json.Marshal(finalDream)

	mu.Lock()
	steps[StepSave] = StepInfo{Status: StepDone}
	finalSteps := cloneSteps(steps)
	mu.Unlock()
	stepsBytes, _ := json.Marshal(finalSteps)

	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, e := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET status = 'done', stage = 'artwork', progress = 1.0, steps_json = ?, result_json = ?, last_error = NULL, updated_at = ? WHERE id = ?`,
			string(stepsBytes), string(resJSON), time.Now().UTC().Format(time.RFC3339), job.ID,
		)
		return e
	})

	m.publish(Event{
		JobID:    job.ID,
		DreamID:  job.DreamID,
		Kind:     job.Kind,
		Stage:    StepArtwork,
		Progress: 1.0,
		Status:   "done",
		Steps:    finalSteps,
		Dream:    &finalDream,
	})
}

func (m *Manager) finalizeFailure(ctx context.Context, job Job, steps StepsMap, msg string) {
	snapSteps := cloneSteps(steps)
	stage, prog := deriveLegacyStage(snapSteps)
	m.persistSteps(ctx, job.ID, "failed", stage, prog, snapSteps, &msg)
	_ = m.dreamStore.SetDreamStatus(ctx, job.UserID, job.DreamID, "failed")
	dreamSnap, _ := m.dreamStore.GetDream(ctx, job.UserID, job.DreamID)
	m.publish(Event{
		JobID:    job.ID,
		DreamID:  job.DreamID,
		Kind:     job.Kind,
		Stage:    stage,
		Progress: prog,
		Status:   "failed",
		Steps:    snapSteps,
		Error:    &msg,
		Dream:    &dreamSnap,
	})
}

func (m *Manager) persistSteps(ctx context.Context, jobID, jobStatus, stage string, progress float64, steps StepsMap, lastErr *string) {
	b, _ := json.Marshal(steps)
	var errVal sql.NullString
	if lastErr != nil && *lastErr != "" {
		errVal = sql.NullString{String: *lastErr, Valid: true}
	}
	_ = m.dbStore.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx,
			`UPDATE ai_jobs SET status = ?, stage = ?, progress = ?, steps_json = ?, last_error = ?, updated_at = ? WHERE id = ?`,
			jobStatus, stage, progress, string(b), errVal, time.Now().UTC().Format(time.RFC3339), jobID,
		)
		return err
	})
}

func friendlyStepError(locale, step string, err error) string {
	en := locale == "en"
	if errors.Is(err, ai.ErrAINotConfigured) {
		if en {
			return "AI service is temporarily unavailable."
		}
		return "Сервис ИИ временно недоступен."
	}
	if err != nil && strings.Contains(strings.ToLower(err.Error()), "empty audio transcription") {
		if en {
			return "Could not recognize speech in the recording."
		}
		return "Не удалось распознать речь в записи."
	}
	switch step {
	case StepTranscribe:
		if en {
			return "Could not transcribe the voice recording. You can retry this step."
		}
		return "Не удалось расшифровать запись. Можно повторить этот этап."
	case StepArtwork:
		if en {
			return "Could not generate the dream cover. You can retry just the cover."
		}
		return "Не удалось создать изображение. Можно повторить только генерацию обложки."
	case StepSave:
		if en {
			return "Could not save results. Please retry."
		}
		return "Не удалось сохранить результаты. Попробуй повторить."
	default:
		if en {
			return "Could not complete dream analysis. You can retry this step."
		}
		return "Не удалось разобрать сон. Можно повторить этот этап."
	}
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanJob(r rowScanner) (Job, error) {
	var j Job
	var stepsRaw sql.NullString
	var ap, am, le sql.NullString
	if err := r.Scan(
		&j.ID, &j.UserID, &j.DreamID, &j.Kind, &j.Stage, &j.Progress, &j.Status,
		&stepsRaw, &ap, &am, &j.Locale, &j.Attempts, &j.MaxAttempts, &le, &j.CreatedAt, &j.UpdatedAt,
	); err != nil {
		return Job{}, err
	}
	j.Steps = parseSteps(stepsRaw.String, j.Kind)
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
