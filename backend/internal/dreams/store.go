package dreams

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"time"

	"dreamspace/backend/internal/db"

	"github.com/google/uuid"
)

var ErrNotFound = errors.New("not found")

type Store struct {
	db *db.Store
}

func NewStore(store *db.Store) *Store {
	return &Store{db: store}
}

// Push applies client offline-first mutations atomically with LWW + dreamer-first preservation.
func (s *Store) Push(ctx context.Context, userID string, req SyncPushRequest) (SyncPushResponse, error) {
	var resp SyncPushResponse
	now := time.Now().UTC().Format(time.RFC3339)

	err := s.db.WithWriteTx(ctx, func(tx *sql.Tx) error {
		var version int64
		bump := func() (int64, error) {
			v, err := db.NextSyncVersion(ctx, tx, userID)
			if err != nil {
				return 0, err
			}
			version = v
			return v, nil
		}

		// 1. Elements first so dream_links can reference them cleanly.
		for _, el := range req.Elements {
			if el.ID == "" || !ValidElementKinds[el.Kind] {
				continue
			}
			v, err := bump()
			if err != nil {
				return err
			}
			if err := upsertElementTx(ctx, tx, userID, el, now, v); err != nil {
				return err
			}
			resp.Applied.Elements++
		}

		// 2. Characters
		for _, ch := range req.Characters {
			if ch.ID == "" {
				continue
			}
			v, err := bump()
			if err != nil {
				return err
			}
			if err := upsertCharacterTx(ctx, tx, userID, ch, now, v); err != nil {
				return err
			}
			resp.Applied.Characters++
		}

		// 3. Dreams + links
		for _, d := range req.Dreams {
			if d.ID == "" || d.Demo {
				// Demo dreams stay local only; never pollute user's cloud journal.
				continue
			}
			v, err := bump()
			if err != nil {
				return err
			}
			if err := upsertDreamTx(ctx, tx, userID, d, now, v); err != nil {
				return err
			}
			resp.Applied.Dreams++
		}

		// 4. Character match verdicts
		for _, m := range req.Matches {
			if m.DreamID == "" || m.CandidateID == "" {
				continue
			}
			v, err := bump()
			if err != nil {
				return err
			}
			if err := upsertMatchTx(ctx, tx, userID, m, now, v); err != nil {
				return err
			}
			resp.Applied.Matches++
		}

		// 5. Preferences
		for _, p := range req.Preferences {
			if !SyncablePreferenceKeys[p.Key] {
				continue
			}
			v, err := bump()
			if err != nil {
				return err
			}
			ts := p.UpdatedAt
			if ts == "" {
				ts = now
			}
			if _, err := tx.ExecContext(ctx,
				`INSERT INTO user_preferences(user_id, pref_key, pref_value, updated_at, sync_version)
				 VALUES (?, ?, ?, ?, ?)
				 ON CONFLICT(user_id, pref_key) DO UPDATE SET
				   pref_value = CASE WHEN excluded.updated_at >= user_preferences.updated_at THEN excluded.pref_value ELSE user_preferences.pref_value END,
				   updated_at = MAX(user_preferences.updated_at, excluded.updated_at),
				   sync_version = excluded.sync_version`,
				userID, p.Key, p.Value, ts, v,
			); err != nil {
				return err
			}
			resp.Applied.Preferences++
		}

		if version == 0 {
			_ = tx.QueryRowContext(ctx, `SELECT COALESCE(version, 0) FROM sync_counters WHERE user_id = ?`, userID).Scan(&version)
		}
		resp.ServerSyncVersion = version
		return nil
	})
	return resp, err
}

// Pull returns all records changed strictly after `since`.
func (s *Store) Pull(ctx context.Context, userID string, since int64, limit int) (SyncPullResponse, error) {
	if limit <= 0 || limit > 500 {
		limit = 200
	}
	resp := SyncPullResponse{
		Dreams:      []Dream{},
		Elements:    []DreamElement{},
		Characters:  []DreamCharacter{},
		Matches:     []CharacterMatch{},
		Preferences: []PreferenceItem{},
	}

	_ = s.db.DB.QueryRowContext(ctx, `SELECT COALESCE(version, 0) FROM sync_counters WHERE user_id = ?`, userID).Scan(&resp.ServerSyncVersion)

	// Elements
	elRows, err := s.db.DB.QueryContext(ctx,
		`SELECT id, name, kind, updated_at, deleted_at FROM elements
		 WHERE user_id = ? AND sync_version > ? ORDER BY sync_version ASC LIMIT ?`,
		userID, since, limit,
	)
	if err != nil {
		return resp, err
	}
	for elRows.Next() {
		var el DreamElement
		var del sql.NullString
		if err := elRows.Scan(&el.ID, &el.Name, &el.Kind, &el.UpdatedAt, &del); err != nil {
			_ = elRows.Close()
			return resp, err
		}
		if del.Valid {
			el.DeletedAt = &del.String
		}
		resp.Elements = append(resp.Elements, el)
	}
	_ = elRows.Close()

	// Characters
	chRows, err := s.db.DB.QueryContext(ctx,
		`SELECT id, name, relation, notes, created_at, updated_at, deleted_at, sync_version
		 FROM characters WHERE user_id = ? AND sync_version > ? ORDER BY sync_version ASC LIMIT ?`,
		userID, since, limit,
	)
	if err != nil {
		return resp, err
	}
	for chRows.Next() {
		var ch DreamCharacter
		var rel, notes, upd, del sql.NullString
		if err := chRows.Scan(&ch.ID, &ch.Name, &rel, &notes, &ch.CreatedAt, &upd, &del, &ch.SyncVersion); err != nil {
			_ = chRows.Close()
			return resp, err
		}
		if rel.Valid {
			ch.Relation = &rel.String
		}
		if notes.Valid {
			ch.Notes = &notes.String
		}
		if upd.Valid {
			ch.UpdatedAt = &upd.String
		}
		if del.Valid {
			ch.DeletedAt = &del.String
		}
		resp.Characters = append(resp.Characters, ch)
	}
	_ = chRows.Close()

	// Dreams (+1 to detect hasMore)
	dRows, err := s.db.DB.QueryContext(ctx,
		`SELECT id, title, description, dream_date, mood, type, theme, recurring,
		        lucidity, vividness, favorite, artwork, demo, source, status,
		        bedtime_tags_json, ai_suggested, user_edited_fields_json,
		        interpretation_json, created_at, updated_at, deleted_at, sync_version
		 FROM dreams WHERE user_id = ? AND sync_version > ? ORDER BY sync_version ASC LIMIT ?`,
		userID, since, limit+1,
	)
	if err != nil {
		return resp, err
	}
	for dRows.Next() {
		d, err := scanDream(dRows)
		if err != nil {
			_ = dRows.Close()
			return resp, err
		}
		if len(resp.Dreams) >= limit {
			resp.HasMore = true
			break
		}
		resp.Dreams = append(resp.Dreams, d)
	}
	_ = dRows.Close()

	// Hydrate elements for returned dreams
	for i := range resp.Dreams {
		els, err := s.dreamElements(ctx, userID, resp.Dreams[i].ID)
		if err != nil {
			return resp, err
		}
		resp.Dreams[i].Elements = els
	}

	// Matches
	mRows, err := s.db.DB.QueryContext(ctx,
		`SELECT dream_id, candidate_id, candidate_name, mention, role_in_dream, reason,
		        confidence, resolved, updated_at, sync_version
		 FROM character_matches WHERE user_id = ? AND sync_version > ? ORDER BY sync_version ASC LIMIT ?`,
		userID, since, limit,
	)
	if err != nil {
		return resp, err
	}
	for mRows.Next() {
		var m CharacterMatch
		var mention, role, reason sql.NullString
		var resolved sql.NullInt64
		if err := mRows.Scan(&m.DreamID, &m.CandidateID, &m.CandidateName, &mention, &role, &reason,
			&m.Confidence, &resolved, &m.UpdatedAt, &m.SyncVersion); err != nil {
			_ = mRows.Close()
			return resp, err
		}
		if mention.Valid {
			m.Mention = &mention.String
		}
		if role.Valid {
			m.RoleInDream = &role.String
		}
		if reason.Valid {
			m.Reason = &reason.String
		}
		if resolved.Valid {
			v := resolved.Int64 != 0
			m.Resolved = &v
		}
		resp.Matches = append(resp.Matches, m)
	}
	_ = mRows.Close()

	// Preferences
	pRows, err := s.db.DB.QueryContext(ctx,
		`SELECT pref_key, pref_value, updated_at FROM user_preferences
		 WHERE user_id = ? AND sync_version > ? ORDER BY sync_version ASC`,
		userID, since,
	)
	if err != nil {
		return resp, err
	}
	for pRows.Next() {
		var p PreferenceItem
		if err := pRows.Scan(&p.Key, &p.Value, &p.UpdatedAt); err != nil {
			_ = pRows.Close()
			return resp, err
		}
		resp.Preferences = append(resp.Preferences, p)
	}
	_ = pRows.Close()

	return resp, nil
}

func (s *Store) GetDream(ctx context.Context, userID, dreamID string) (Dream, error) {
	row := s.db.DB.QueryRowContext(ctx,
		`SELECT id, title, description, dream_date, mood, type, theme, recurring,
		        lucidity, vividness, favorite, artwork, demo, source, status,
		        bedtime_tags_json, ai_suggested, user_edited_fields_json,
		        interpretation_json, created_at, updated_at, deleted_at, sync_version
		 FROM dreams WHERE user_id = ? AND id = ? AND deleted_at IS NULL`,
		userID, dreamID,
	)
	d, err := scanDream(row)
	if errors.Is(err, sql.ErrNoRows) {
		return Dream{}, ErrNotFound
	}
	if err != nil {
		return Dream{}, err
	}
	els, err := s.dreamElements(ctx, userID, d.ID)
	if err != nil {
		return Dream{}, err
	}
	d.Elements = els
	return d, nil
}

func (s *Store) EnsureDreamForAudio(ctx context.Context, userID, dreamID, dreamDate string) error {
	now := time.Now().UTC().Format(time.RFC3339)
	if dreamDate == "" {
		dreamDate = time.Now().UTC().Format("2006-01-02")
	}
	return s.db.WithWriteTx(ctx, func(tx *sql.Tx) error {
		var exists int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(1) FROM dreams WHERE user_id = ? AND id = ?`, userID, dreamID).Scan(&exists); err != nil {
			return err
		}
		v, err := db.NextSyncVersion(ctx, tx, userID)
		if err != nil {
			return err
		}
		if exists == 0 {
			_, err = tx.ExecContext(ctx,
				`INSERT INTO dreams(user_id, id, title, description, dream_date, type, artwork, source, status, created_at, updated_at, sync_version)
				 VALUES (?, ?, '', '', ?, 'normal', 'moon_library', 'dictated', 'queued', ?, ?, ?)`,
				userID, dreamID, dreamDate, now, now, v,
			)
			return err
		}
		_, err = tx.ExecContext(ctx,
			`UPDATE dreams SET source = 'dictated', status = 'queued', updated_at = ?, sync_version = ? WHERE user_id = ? AND id = ?`,
			now, v, userID, dreamID,
		)
		return err
	})
}

func (s *Store) ListCharacters(ctx context.Context, userID string) ([]DreamCharacter, error) {
	rows, err := s.db.DB.QueryContext(ctx,
		`SELECT id, name, relation, notes, created_at, updated_at, sync_version
		 FROM characters WHERE user_id = ? AND deleted_at IS NULL ORDER BY name ASC`,
		userID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []DreamCharacter{}
	for rows.Next() {
		var ch DreamCharacter
		var rel, notes, upd sql.NullString
		if err := rows.Scan(&ch.ID, &ch.Name, &rel, &notes, &ch.CreatedAt, &upd, &ch.SyncVersion); err != nil {
			return nil, err
		}
		if rel.Valid {
			ch.Relation = &rel.String
		}
		if notes.Valid {
			ch.Notes = &notes.String
		}
		if upd.Valid {
			ch.UpdatedAt = &upd.String
		}
		out = append(out, ch)
	}
	return out, nil
}

func (s *Store) SetDreamStatus(ctx context.Context, userID, dreamID, status string) error {
	now := time.Now().UTC().Format(time.RFC3339)
	return s.db.WithWriteTx(ctx, func(tx *sql.Tx) error {
		v, err := db.NextSyncVersion(ctx, tx, userID)
		if err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx,
			`UPDATE dreams SET status = ?, updated_at = ?, sync_version = ? WHERE user_id = ? AND id = ?`,
			status, now, v, userID, dreamID,
		)
		return err
	})
}

func (s *Store) UpdateDreamTranscript(ctx context.Context, userID, dreamID, transcript string) error {
	now := time.Now().UTC().Format(time.RFC3339)
	return s.db.WithWriteTx(ctx, func(tx *sql.Tx) error {
		v, err := db.NextSyncVersion(ctx, tx, userID)
		if err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx,
			`UPDATE dreams SET description = ?, updated_at = ?, sync_version = ? WHERE user_id = ? AND id = ?`,
			strings.TrimSpace(transcript), now, v, userID, dreamID,
		)
		return err
	})
}

// ApplyAIResult merges AI analysis/artwork into a dream while strictly honoring
// dreamer-first edits (any field the dreamer already set is never overwritten).
func (s *Store) ApplyAIResult(ctx context.Context, userID, dreamID string, res AIProcessingResult) (Dream, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	var updated Dream

	err := s.db.WithWriteTx(ctx, func(tx *sql.Tx) error {
		row := tx.QueryRowContext(ctx,
			`SELECT id, title, description, dream_date, mood, type, theme, recurring,
			        lucidity, vividness, favorite, artwork, demo, source, status,
			        bedtime_tags_json, ai_suggested, user_edited_fields_json,
			        interpretation_json, created_at, updated_at, deleted_at, sync_version
			 FROM dreams WHERE user_id = ? AND id = ? AND deleted_at IS NULL`,
			userID, dreamID,
		)
		cur, err := scanDream(row)
		if err != nil {
			return err
		}

		edited := map[string]bool{}
		for _, f := range cur.UserEditedFields {
			edited[f] = true
		}

		if res.Transcript != nil && strings.TrimSpace(*res.Transcript) != "" && strings.TrimSpace(cur.Description) == "" {
			cur.Description = strings.TrimSpace(*res.Transcript)
		}
		if res.SuggestedTitle != nil && strings.TrimSpace(*res.SuggestedTitle) != "" {
			t := strings.TrimSpace(cur.Title)
			if !edited["title"] && (t == "" || t == "Без названия" || t == "Untitled dream") {
				cur.Title = strings.TrimSpace(*res.SuggestedTitle)
			}
		}
		if res.Mood != nil && ValidMoods[*res.Mood] && !edited["mood"] && cur.Mood == nil {
			cur.Mood = res.Mood
			cur.AISuggested = true
		}
		if res.Type != nil && ValidTypes[*res.Type] && !edited["type"] && cur.Type == "normal" {
			cur.Type = *res.Type
		}
		if res.Theme != nil && ValidThemes[*res.Theme] && !edited["theme"] && cur.Theme == nil {
			cur.Theme = res.Theme
			cur.AISuggested = true
		}
		if res.Lucidity != nil && !edited["lucidity"] && cur.Lucidity == nil {
			val := clampInt(*res.Lucidity, 0, 100)
			cur.Lucidity = &val
		}
		if res.Vividness != nil && !edited["vividness"] && cur.Vividness == nil {
			val := clampInt(*res.Vividness, 0, 100)
			cur.Vividness = &val
		}
		if res.Recurring != nil && !edited["recurring"] && !cur.Recurring && *res.Recurring {
			cur.Recurring = true
		}
		if res.Artwork != nil && strings.TrimSpace(*res.Artwork) != "" && !edited["artwork"] {
			cur.Artwork = strings.TrimSpace(*res.Artwork)
		}
		if res.Interpretation != nil {
			cur.Interpretation = res.Interpretation
		}

		v, err := db.NextSyncVersion(ctx, tx, userID)
		if err != nil {
			return err
		}

		var interpJSON sql.NullString
		if cur.Interpretation != nil {
			b, _ := json.Marshal(cur.Interpretation)
			interpJSON = sql.NullString{String: string(b), Valid: true}
		}
		targetStatus := res.TargetStatus
		if targetStatus == "" {
			targetStatus = "done"
		}
		cur.Status = &targetStatus
		cur.UpdatedAt = now
		cur.SyncVersion = v

		if _, err := tx.ExecContext(ctx,
			`UPDATE dreams SET
			   title = ?, description = ?, mood = ?, type = ?, theme = ?, recurring = ?,
			   lucidity = ?, vividness = ?, artwork = ?, status = ?, ai_suggested = ?,
			   interpretation_json = ?, analysis_hash = ?, updated_at = ?, sync_version = ?
			 WHERE user_id = ? AND id = ?`,
			cur.Title, cur.Description, nullableString(cur.Mood), cur.Type, nullableString(cur.Theme),
			boolToInt(cur.Recurring), nullableInt(cur.Lucidity), nullableInt(cur.Vividness),
			cur.Artwork, targetStatus, boolToInt(cur.AISuggested), interpJSON,
			nullIfEmpty(res.AnalysisHash), now, v, userID, dreamID,
		); err != nil {
			return err
		}

		// Attach AI-discovered elements (preserving existing links).
		for _, el := range res.Elements {
			if !ValidElementKinds[el.Kind] || strings.TrimSpace(el.Name) == "" {
				continue
			}
			elID, err := ensureElementByNormalizedTx(ctx, tx, userID, el.Name, el.Kind, now)
			if err != nil {
				return err
			}
			if _, err := tx.ExecContext(ctx,
				`INSERT OR IGNORE INTO dream_links(user_id, dream_id, element_id) VALUES (?, ?, ?)`,
				userID, dreamID, elID,
			); err != nil {
				return err
			}
		}

		// Persist suggested character matches while preserving any prior user verdict.
		for _, m := range res.Matches {
			if m.CandidateID == "" {
				continue
			}
			mv, err := db.NextSyncVersion(ctx, tx, userID)
			if err != nil {
				return err
			}
			m.DreamID = dreamID
			if err := upsertMatchPreservingVerdictTx(ctx, tx, userID, m, now, mv); err != nil {
				return err
			}
		}

		els, err := dreamElementsTx(ctx, tx, userID, dreamID)
		if err != nil {
			return err
		}
		cur.Elements = els
		updated = cur
		return nil
	})
	return updated, err
}

func (s *Store) SaveCover(ctx context.Context, userID, dreamID, coverID, filePath, thumbPath, contentType, promptUsed, etag string, sizeBytes int64) error {
	now := time.Now().UTC().Format(time.RFC3339)
	return s.db.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx,
			`INSERT INTO covers(id, user_id, dream_id, file_path, thumb_path, content_type, prompt_used, etag, size_bytes, created_at)
			 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			coverID, userID, dreamID, filePath, thumbPath, contentType, promptUsed, etag, sizeBytes, now,
		)
		return err
	})
}

type CoverRecord struct {
	ID          string
	UserID      string
	DreamID     string
	FilePath    string
	ThumbPath   string
	ContentType string
	ETag        string
}

func (s *Store) GetCover(ctx context.Context, userID, coverID string) (CoverRecord, error) {
	var c CoverRecord
	err := s.db.DB.QueryRowContext(ctx,
		`SELECT id, user_id, dream_id, file_path, thumb_path, content_type, etag
		 FROM covers WHERE id = ? AND user_id = ?`, coverID, userID,
	).Scan(&c.ID, &c.UserID, &c.DreamID, &c.FilePath, &c.ThumbPath, &c.ContentType, &c.ETag)
	if errors.Is(err, sql.ErrNoRows) {
		return CoverRecord{}, ErrNotFound
	}
	return c, err
}

func upsertElementTx(ctx context.Context, tx *sql.Tx, userID string, el DreamElement, now string, version int64) error {
	name := strings.TrimSpace(el.Name)
	norm := NormalizeText(name)
	ts := el.UpdatedAt
	if ts == "" {
		ts = now
	}
	_, err := tx.ExecContext(ctx,
		`INSERT INTO elements(user_id, id, name, normalized, kind, updated_at, deleted_at, sync_version)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(user_id, id) DO UPDATE SET
		   name = CASE WHEN excluded.updated_at >= elements.updated_at THEN excluded.name ELSE elements.name END,
		   normalized = CASE WHEN excluded.updated_at >= elements.updated_at THEN excluded.normalized ELSE elements.normalized END,
		   kind = CASE WHEN excluded.updated_at >= elements.updated_at THEN excluded.kind ELSE elements.kind END,
		   deleted_at = CASE WHEN excluded.updated_at >= elements.updated_at THEN excluded.deleted_at ELSE elements.deleted_at END,
		   updated_at = MAX(elements.updated_at, excluded.updated_at),
		   sync_version = excluded.sync_version`,
		userID, el.ID, name, norm, el.Kind, ts, nullableString(el.DeletedAt), version,
	)
	return err
}

func ensureElementByNormalizedTx(ctx context.Context, tx *sql.Tx, userID, name, kind, now string) (string, error) {
	norm := NormalizeText(name)
	var id string
	err := tx.QueryRowContext(ctx,
		`SELECT id FROM elements WHERE user_id = ? AND normalized = ? AND kind = ? AND deleted_at IS NULL LIMIT 1`,
		userID, norm, kind,
	).Scan(&id)
	if err == nil {
		return id, nil
	}
	id = uuid.NewString()
	v, err := db.NextSyncVersion(ctx, tx, userID)
	if err != nil {
		return "", err
	}
	if _, err := tx.ExecContext(ctx,
		`INSERT INTO elements(user_id, id, name, normalized, kind, updated_at, sync_version)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`,
		userID, id, strings.TrimSpace(name), norm, kind, now, v,
	); err != nil {
		return "", err
	}
	return id, nil
}

func upsertCharacterTx(ctx context.Context, tx *sql.Tx, userID string, ch DreamCharacter, now string, version int64) error {
	created := ch.CreatedAt
	if created == "" {
		created = now
	}
	upd := now
	if ch.UpdatedAt != nil && *ch.UpdatedAt != "" {
		upd = *ch.UpdatedAt
	}
	_, err := tx.ExecContext(ctx,
		`INSERT INTO characters(user_id, id, name, relation, notes, created_at, updated_at, deleted_at, sync_version)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(user_id, id) DO UPDATE SET
		   name = CASE WHEN excluded.updated_at >= characters.updated_at THEN excluded.name ELSE characters.name END,
		   relation = CASE WHEN excluded.updated_at >= characters.updated_at THEN excluded.relation ELSE characters.relation END,
		   notes = CASE WHEN excluded.updated_at >= characters.updated_at THEN excluded.notes ELSE characters.notes END,
		   deleted_at = CASE WHEN excluded.updated_at >= characters.updated_at THEN excluded.deleted_at ELSE characters.deleted_at END,
		   updated_at = MAX(characters.updated_at, excluded.updated_at),
		   sync_version = excluded.sync_version`,
		userID, ch.ID, strings.TrimSpace(ch.Name), nullableString(ch.Relation), nullableString(ch.Notes),
		created, upd, nullableString(ch.DeletedAt), version,
	)
	return err
}

func upsertDreamTx(ctx context.Context, tx *sql.Tx, userID string, d Dream, now string, version int64) error {
	created := d.CreatedAt
	if created == "" {
		created = now
	}
	updated := d.UpdatedAt
	if updated == "" {
		updated = now
	}
	dreamType := d.Type
	if !ValidTypes[dreamType] {
		dreamType = "normal"
	}
	source := d.Source
	if source != "dictated" {
		source = "typed"
	}
	artwork := d.Artwork
	if artwork == "" {
		artwork = "moon_library"
	}
	bedtimeBytes, _ := json.Marshal(nonNilSlice(d.BedtimeTags))
	editedBytes, _ := json.Marshal(nonNilSlice(d.UserEditedFields))
	var interpJSON sql.NullString
	if d.Interpretation != nil {
		b, _ := json.Marshal(d.Interpretation)
		interpJSON = sql.NullString{String: string(b), Valid: true}
	}

	// Check existing server state to preserve server-generated interpretation / cover if client didn't overwrite it.
	var existingUpdated string
	var existingInterp sql.NullString
	var existingArtwork string
	err := tx.QueryRowContext(ctx,
		`SELECT updated_at, interpretation_json, artwork FROM dreams WHERE user_id = ? AND id = ?`,
		userID, d.ID,
	).Scan(&existingUpdated, &existingInterp, &existingArtwork)

	if err == nil {
		if existingUpdated > updated && d.DeletedAt == nil {
			// Server has a strictly newer update; skip overwriting stale client payload.
			return nil
		}
		if !interpJSON.Valid && existingInterp.Valid {
			interpJSON = existingInterp
		}
		if strings.HasPrefix(existingArtwork, "cover:") && !strings.HasPrefix(artwork, "cover:") {
			edited := map[string]bool{}
			for _, f := range d.UserEditedFields {
				edited[f] = true
			}
			if !edited["artwork"] {
				artwork = existingArtwork
			}
		}
	}

	if _, err := tx.ExecContext(ctx,
		`INSERT INTO dreams(
		   user_id, id, title, description, dream_date, mood, type, theme, recurring,
		   lucidity, vividness, favorite, artwork, demo, source, status,
		   bedtime_tags_json, ai_suggested, user_edited_fields_json, interpretation_json,
		   created_at, updated_at, deleted_at, sync_version
		 ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(user_id, id) DO UPDATE SET
		   title = excluded.title,
		   description = excluded.description,
		   dream_date = excluded.dream_date,
		   mood = excluded.mood,
		   type = excluded.type,
		   theme = excluded.theme,
		   recurring = excluded.recurring,
		   lucidity = excluded.lucidity,
		   vividness = excluded.vividness,
		   favorite = excluded.favorite,
		   artwork = excluded.artwork,
		   source = excluded.source,
		   status = COALESCE(excluded.status, dreams.status),
		   bedtime_tags_json = excluded.bedtime_tags_json,
		   ai_suggested = excluded.ai_suggested,
		   user_edited_fields_json = excluded.user_edited_fields_json,
		   interpretation_json = COALESCE(excluded.interpretation_json, dreams.interpretation_json),
		   updated_at = excluded.updated_at,
		   deleted_at = excluded.deleted_at,
		   sync_version = excluded.sync_version`,
		userID, d.ID, d.Title, d.Description, d.Date, nullableString(d.Mood), dreamType,
		nullableString(d.Theme), boolToInt(d.Recurring), nullableInt(d.Lucidity),
		nullableInt(d.Vividness), boolToInt(d.Favorite), artwork, source,
		nullableString(d.Status), string(bedtimeBytes), boolToInt(d.AISuggested),
		string(editedBytes), interpJSON, created, updated, nullableString(d.DeletedAt), version,
	); err != nil {
		return err
	}

	if d.DeletedAt == nil && d.Elements != nil {
		if _, err := tx.ExecContext(ctx, `DELETE FROM dream_links WHERE user_id = ? AND dream_id = ?`, userID, d.ID); err != nil {
			return err
		}
		for _, el := range d.Elements {
			if !ValidElementKinds[el.Kind] || strings.TrimSpace(el.Name) == "" {
				continue
			}
			elID := el.ID
			if elID == "" {
				elID = uuid.NewString()
			}
			// Upsert element if missing
			var exists int
			_ = tx.QueryRowContext(ctx, `SELECT COUNT(1) FROM elements WHERE user_id = ? AND id = ?`, userID, elID).Scan(&exists)
			if exists == 0 {
				var existingID string
				err := tx.QueryRowContext(ctx,
					`SELECT id FROM elements WHERE user_id = ? AND normalized = ? AND kind = ? AND deleted_at IS NULL LIMIT 1`,
					userID, NormalizeText(el.Name), el.Kind,
				).Scan(&existingID)
				if err == nil {
					elID = existingID
				} else {
					ev, err := db.NextSyncVersion(ctx, tx, userID)
					if err != nil {
						return err
					}
					el.ID = elID
					if err := upsertElementTx(ctx, tx, userID, el, now, ev); err != nil {
						return err
					}
				}
			}
			if _, err := tx.ExecContext(ctx,
				`INSERT OR IGNORE INTO dream_links(user_id, dream_id, element_id) VALUES (?, ?, ?)`,
				userID, d.ID, elID,
			); err != nil {
				return err
			}
		}
	}
	return nil
}

func upsertMatchTx(ctx context.Context, tx *sql.Tx, userID string, m CharacterMatch, now string, version int64) error {
	ts := m.UpdatedAt
	if ts == "" {
		ts = now
	}
	_, err := tx.ExecContext(ctx,
		`INSERT INTO character_matches(user_id, dream_id, candidate_id, candidate_name, mention, role_in_dream, reason, confidence, resolved, updated_at, sync_version)
		 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		 ON CONFLICT(user_id, dream_id, candidate_id) DO UPDATE SET
		   candidate_name = excluded.candidate_name,
		   mention = COALESCE(excluded.mention, character_matches.mention),
		   role_in_dream = COALESCE(excluded.role_in_dream, character_matches.role_in_dream),
		   reason = COALESCE(excluded.reason, character_matches.reason),
		   confidence = excluded.confidence,
		   resolved = COALESCE(excluded.resolved, character_matches.resolved),
		   updated_at = MAX(character_matches.updated_at, excluded.updated_at),
		   sync_version = excluded.sync_version`,
		userID, m.DreamID, m.CandidateID, m.CandidateName, nullableString(m.Mention),
		nullableString(m.RoleInDream), nullableString(m.Reason), m.Confidence,
		nullableBool(m.Resolved), ts, version,
	)
	return err
}

func upsertMatchPreservingVerdictTx(ctx context.Context, tx *sql.Tx, userID string, m CharacterMatch, now string, version int64) error {
	var existingResolved sql.NullInt64
	err := tx.QueryRowContext(ctx,
		`SELECT resolved FROM character_matches WHERE user_id = ? AND dream_id = ? AND candidate_id = ?`,
		userID, m.DreamID, m.CandidateID,
	).Scan(&existingResolved)
	if err == nil && existingResolved.Valid {
		v := existingResolved.Int64 != 0
		m.Resolved = &v
	}
	return upsertMatchTx(ctx, tx, userID, m, now, version)
}

func (s *Store) dreamElements(ctx context.Context, userID, dreamID string) ([]DreamElement, error) {
	rows, err := s.db.DB.QueryContext(ctx,
		`SELECT e.id, e.name, e.kind, e.updated_at FROM dream_links l
		 JOIN elements e ON e.user_id = l.user_id AND e.id = l.element_id
		 WHERE l.user_id = ? AND l.dream_id = ? AND e.deleted_at IS NULL
		 ORDER BY e.kind, e.name`,
		userID, dreamID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []DreamElement{}
	for rows.Next() {
		var el DreamElement
		if err := rows.Scan(&el.ID, &el.Name, &el.Kind, &el.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, el)
	}
	return out, nil
}

func dreamElementsTx(ctx context.Context, tx *sql.Tx, userID, dreamID string) ([]DreamElement, error) {
	rows, err := tx.QueryContext(ctx,
		`SELECT e.id, e.name, e.kind, e.updated_at FROM dream_links l
		 JOIN elements e ON e.user_id = l.user_id AND e.id = l.element_id
		 WHERE l.user_id = ? AND l.dream_id = ? AND e.deleted_at IS NULL
		 ORDER BY e.kind, e.name`,
		userID, dreamID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []DreamElement{}
	for rows.Next() {
		var el DreamElement
		if err := rows.Scan(&el.ID, &el.Name, &el.Kind, &el.UpdatedAt); err != nil {
			return nil, err
		}
		out = append(out, el)
	}
	return out, nil
}

type rowScanner interface {
	Scan(dest ...any) error
}

func scanDream(r rowScanner) (Dream, error) {
	var d Dream
	var mood, theme, status, bedtimeJSON, editedJSON, interpJSON, del sql.NullString
	var recurring, fav, demo, aiSug int
	var luc, viv sql.NullInt64

	if err := r.Scan(
		&d.ID, &d.Title, &d.Description, &d.Date, &mood, &d.Type, &theme, &recurring,
		&luc, &viv, &fav, &d.Artwork, &demo, &d.Source, &status,
		&bedtimeJSON, &aiSug, &editedJSON, &interpJSON,
		&d.CreatedAt, &d.UpdatedAt, &del, &d.SyncVersion,
	); err != nil {
		return Dream{}, err
	}
	if mood.Valid {
		d.Mood = &mood.String
	}
	if theme.Valid {
		d.Theme = &theme.String
	}
	if status.Valid {
		d.Status = &status.String
	}
	if luc.Valid {
		v := int(luc.Int64)
		d.Lucidity = &v
	}
	if viv.Valid {
		v := int(viv.Int64)
		d.Vividness = &v
	}
	d.Recurring = recurring != 0
	d.Favorite = fav != 0
	d.Demo = demo != 0
	d.AISuggested = aiSug != 0
	d.Elements = []DreamElement{}
	d.BedtimeTags = []string{}
	if bedtimeJSON.Valid && bedtimeJSON.String != "" {
		_ = json.Unmarshal([]byte(bedtimeJSON.String), &d.BedtimeTags)
	}
	if editedJSON.Valid && editedJSON.String != "" {
		_ = json.Unmarshal([]byte(editedJSON.String), &d.UserEditedFields)
	}
	if interpJSON.Valid && interpJSON.String != "" {
		var interp DreamInterpretation
		if err := json.Unmarshal([]byte(interpJSON.String), &interp); err == nil {
			d.Interpretation = &interp
		}
	}
	if del.Valid {
		d.DeletedAt = &del.String
	}
	return d, nil
}

func nullableString(s *string) sql.NullString {
	if s == nil {
		return sql.NullString{}
	}
	return sql.NullString{String: *s, Valid: true}
}

func nullIfEmpty(s string) sql.NullString {
	if s == "" {
		return sql.NullString{}
	}
	return sql.NullString{String: s, Valid: true}
}

func nullableInt(n *int) sql.NullInt64 {
	if n == nil {
		return sql.NullInt64{}
	}
	return sql.NullInt64{Int64: int64(*n), Valid: true}
}

func nullableBool(b *bool) sql.NullInt64 {
	if b == nil {
		return sql.NullInt64{}
	}
	if *b {
		return sql.NullInt64{Int64: 1, Valid: true}
	}
	return sql.NullInt64{Int64: 0, Valid: true}
}

func boolToInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

func clampInt(v, lo, hi int) int {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func nonNilSlice(s []string) []string {
	if s == nil {
		return []string{}
	}
	return s
}

// ComputeAnalysisHash creates a deterministic fingerprint of dream text + bedtime context.
func ComputeAnalysisHash(d Dream, locale string) string {
	return fmt.Sprintf("%s|%s|%s|%s", locale, NormalizeText(d.Title), NormalizeText(d.Description), strings.Join(d.BedtimeTags, ","))
}
