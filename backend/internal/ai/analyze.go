package ai

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"sort"
	"strings"
	"time"

	"dreamspace/backend/internal/dreams"

	"github.com/google/uuid"
)

const dreamAnalysisSystemPrompt = `You are the DreamSpace Dream Analyst — an empathetic, calm, grounded psychological and symbolic dream interpreter.

CRITICAL CONSISTENCY PROTOCOL:
You MUST produce stable, repeatable, deterministic analyses when given the same dream text and context. Follow these exact rubrics without improvisation:

1. LANGUAGE:
   - Write ALL human-readable fields strictly in the requested language ("ru" = natural Russian, "en" = natural English).
   - Keep JSON enum keys strictly in English as specified.

2. MOOD RUBRIC (choose EXACTLY ONE dominant mood):
   - "scary": overt terror, mortal danger, monsters, panic.
   - "anxious": lateness, loss, chase, helplessness, social tension, unease.
   - "sad": grief, farewell, loneliness, longing, loss of someone loved.
   - "romantic": intimacy, warmth, tenderness, love, affection.
   - "happy": joy, celebration, playful freedom, delight.
   - "peaceful": serenity, harmony, floating stillness, deep rest.
   - "calm": quiet observation, neutral clarity, gentle movement.
   - "mysterious": riddles, hidden doors, secrets, enigmatic guidance.
   - "strange": surreal distortion, absurd logic, uncanny transformations (when no stronger emotion above dominates).
   Tie-breaker priority: scary > anxious > sad > romantic > happy > peaceful > mysterious > strange > calm.

3. TYPE RUBRIC (choose EXACTLY ONE):
   - "lucid": ONLY if the dreamer explicitly realizes they are dreaming inside the dream.
   - "falseAwakening": ONLY if the dreamer believes they woke up while still dreaming.
   - "nightmare": ONLY if the dominant mood is "scary" or intense distress wakes the dreamer.
   - "normal": all other dreams.

4. THEME RUBRIC (choose EXACTLY ONE):
   - "relationships": primary focus is interaction/bond/conflict with people.
   - "everyday": familiar daily settings (home, school, work, commute) with realistic tone.
   - "nature": dominant environment is ocean, forest, mountains, sky, animals.
   - "adventure": active journey, quest, travel, train, expedition.
   - "fantasy": magic, impossible mythical worlds, floating islands, castles.
   - "surreal": dreamlike shifts in space/time/gravity or symbolic architecture.

5. NUMERIC RUBRICS (strictly multiples of 5, 0..100):
   - vividness:
     * 20 = brief/vague fragments (<15 words, few sensory cues)
     * 40 = clear outline, limited sensory detail
     * 60 = coherent scenes with clear locations or emotions
     * 80 = rich visual/auditory details, colors, dialogue, atmosphere
     * 95 = hyper-vivid sensory immersion
   - lucidity:
     * 0 = no awareness of dreaming
     * 25 = notices something odd/impossible without realizing it's a dream
     * 50 = half-aware or questioning reality
     * 75 = explicitly realizes "this is a dream"
     * 100 = explicitly directs/controls the dream consciously

6. INTERPRETATION STRUCTURE (grounded psychology, zero fortune-telling/horoscopes):
   - summary: 1–2 crisp sentences capturing the dream's core plot and central inner theme.
   - meaning: 2 concise, thoughtful paragraphs interpreting the dream's emotional and symbolic meaning based strictly on what actually happened in the text.
   - symbolMeanings: 3 to 5 key concrete symbols or places FROM THE TEXT (ordered by importance), each with a 1–2 sentence interpretation tied to how it behaved in THIS dream. Never invent symbols not present in the text.
   - characterRoles: every person, creature, or presence mentioned in the dream, with their concise roleInDream and psychological/relational meaning.
   - emotionalContext: 1–2 sentences analyzing the emotional shift and connecting any provided bedtimeTags (e.g., stress, lateCaffeine, screens) naturally if present.
   - reflectionQuestion: 1 gentle, personal open-ended question ("ты" in Russian / "you" in English).

7. ELEMENTS EXTRACTION (for the Dream Map):
   - Canonical nominative singular form, capitalized, max 4 per category, no duplicates:
     * symbols: concrete objects/motifs (e.g. "Лестница", "Зеркало", "Ключ")
     * places: concrete locations (e.g. "Океан", "Вокзал", "Лес")
     * characters: canonical names/roles of participants (e.g. "Мама", "Незнакомец")

8. CHARACTER DISTRIBUTION & MATCHING:
   - You will receive "knownCharacters": the dreamer's saved character profiles (id, name, relation, notes).
   - For every character appearing in the dream, check if they match a known profile by exact name, Russian/English declension/diminutive (e.g. "маму"/"мамой" -> "Мама"), or matching relation/description.
   - NEVER invent a candidateId! Only emit a match in "characterMatches" when candidateId is copied verbatim from knownCharacters and confidence >= 0.50.
   - Confidence calibration: 0.95 exact name/relation match, 0.75 strong contextual match, 0.55 tentative match.

9. TITLE:
   - Provide a poetic, concise 2–5 word title ("suggestedTitle") capturing the central image.

Return ONLY valid JSON matching the requested schema. No markdown fences, no prose outside JSON.`

type analysisPayload struct {
	SuggestedTitle   string   `json:"suggestedTitle"`
	Mood             string   `json:"mood"`
	Type             string   `json:"type"`
	Theme            string   `json:"theme"`
	Lucidity         int      `json:"lucidity"`
	Vividness        int      `json:"vividness"`
	RecurringHint    bool     `json:"recurringHint"`
	Summary          string   `json:"summary"`
	Meaning          string   `json:"meaning"`
	EmotionalContext string   `json:"emotionalContext"`
	ReflectionQ      string   `json:"reflectionQuestion"`
	SymbolMeanings   []struct {
		Symbol  string `json:"symbol"`
		Meaning string `json:"meaning"`
	} `json:"symbolMeanings"`
	CharacterRoles []struct {
		Name        string `json:"name"`
		RoleInDream string `json:"roleInDream"`
		Meaning     string `json:"meaning"`
	} `json:"characterRoles"`
	Elements struct {
		Symbols    []string `json:"symbols"`
		Places     []string `json:"places"`
		Characters []string `json:"characters"`
	} `json:"elements"`
	CharacterMatches []struct {
		CandidateID   string  `json:"candidateId"`
		CandidateName string  `json:"candidateName"`
		Mention       string  `json:"mention"`
		RoleInDream   string  `json:"roleInDream"`
		Reason        string  `json:"reason"`
		Confidence    float64 `json:"confidence"`
	} `json:"characterMatches"`
}

func analysisJSONSchema() map[string]any {
	return map[string]any{
		"type":                 "object",
		"additionalProperties": false,
		"required": []string{
			"suggestedTitle", "mood", "type", "theme", "lucidity", "vividness",
			"recurringHint", "summary", "meaning", "emotionalContext", "reflectionQuestion",
			"symbolMeanings", "characterRoles", "elements", "characterMatches",
		},
		"properties": map[string]any{
			"suggestedTitle":   map[string]any{"type": "string"},
			"mood":             map[string]any{"type": "string", "enum": []string{"calm", "happy", "sad", "scary", "strange", "romantic", "mysterious", "anxious", "peaceful"}},
			"type":             map[string]any{"type": "string", "enum": []string{"normal", "nightmare", "lucid", "falseAwakening"}},
			"theme":            map[string]any{"type": "string", "enum": []string{"fantasy", "nature", "adventure", "everyday", "relationships", "surreal"}},
			"lucidity":         map[string]any{"type": "integer", "minimum": 0, "maximum": 100},
			"vividness":        map[string]any{"type": "integer", "minimum": 0, "maximum": 100},
			"recurringHint":    map[string]any{"type": "boolean"},
			"summary":          map[string]any{"type": "string"},
			"meaning":          map[string]any{"type": "string"},
			"emotionalContext": map[string]any{"type": "string"},
			"reflectionQuestion": map[string]any{"type": "string"},
			"symbolMeanings": map[string]any{
				"type": "array",
				"items": map[string]any{
					"type":                 "object",
					"additionalProperties": false,
					"required":             []string{"symbol", "meaning"},
					"properties": map[string]any{
						"symbol":  map[string]any{"type": "string"},
						"meaning": map[string]any{"type": "string"},
					},
				},
			},
			"characterRoles": map[string]any{
				"type": "array",
				"items": map[string]any{
					"type":                 "object",
					"additionalProperties": false,
					"required":             []string{"name", "roleInDream", "meaning"},
					"properties": map[string]any{
						"name":        map[string]any{"type": "string"},
						"roleInDream": map[string]any{"type": "string"},
						"meaning":     map[string]any{"type": "string"},
					},
				},
			},
			"elements": map[string]any{
				"type":                 "object",
				"additionalProperties": false,
				"required":             []string{"symbols", "places", "characters"},
				"properties": map[string]any{
					"symbols":    map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
					"places":     map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
					"characters": map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
				},
			},
			"characterMatches": map[string]any{
				"type": "array",
				"items": map[string]any{
					"type":                 "object",
					"additionalProperties": false,
					"required":             []string{"candidateId", "candidateName", "mention", "roleInDream", "reason", "confidence"},
					"properties": map[string]any{
						"candidateId":   map[string]any{"type": "string"},
						"candidateName": map[string]any{"type": "string"},
						"mention":       map[string]any{"type": "string"},
						"roleInDream":   map[string]any{"type": "string"},
						"reason":        map[string]any{"type": "string"},
						"confidence":    map[string]any{"type": "number", "minimum": 0, "maximum": 1},
					},
				},
			},
		},
	}
}

// AnalyzeDream runs the deterministic dream interpretation, metadata extraction,
// and character distribution against the user's known characters.
func (c *Client) AnalyzeDream(ctx context.Context, dream dreams.Dream, knownCharacters []dreams.DreamCharacter, locale string) (dreams.AIProcessingResult, error) {
	if locale != "en" {
		locale = "ru"
	}

	// Sort known characters deterministically so the prompt is byte-identical across runs.
	sortedChars := make([]dreams.DreamCharacter, len(knownCharacters))
	copy(sortedChars, knownCharacters)
	sort.Slice(sortedChars, func(i, j int) bool { return sortedChars[i].ID < sortedChars[j].ID })

	knownByID := make(map[string]dreams.DreamCharacter, len(sortedChars))
	knownPayload := make([]map[string]any, 0, len(sortedChars))
	for _, ch := range sortedChars {
		knownByID[ch.ID] = ch
		knownPayload = append(knownPayload, map[string]any{
			"id":       ch.ID,
			"name":     ch.Name,
			"relation": deref(ch.Relation),
			"notes":    deref(ch.Notes),
		})
	}

	sortedTags := append([]string(nil), dream.BedtimeTags...)
	sort.Strings(sortedTags)

	inputObj := map[string]any{
		"language":        locale,
		"dreamDate":       dream.Date,
		"title":           dream.Title,
		"description":     dream.Description,
		"bedtimeTags":     sortedTags,
		"knownCharacters": knownPayload,
	}
	inputJSON, _ := json.Marshal(inputObj)
	seed := DeterministicSeed(string(inputJSON))

	rawJSON, err := c.ChatJSON(ctx, c.cfg.AIModelAnalysis, dreamAnalysisSystemPrompt, string(inputJSON), seed, analysisJSONSchema())
	if err != nil {
		return dreams.AIProcessingResult{}, err
	}

	var parsed analysisPayload
	if err := json.Unmarshal([]byte(rawJSON), &parsed); err != nil {
		return dreams.AIProcessingResult{}, fmt.Errorf("parse analysis json: %w", err)
	}

	res := dreams.AIProcessingResult{
		AnalysisHash: dreams.ComputeAnalysisHash(dream, locale),
	}

	if title := strings.TrimSpace(parsed.SuggestedTitle); title != "" {
		res.SuggestedTitle = &title
	}
	if dreams.ValidMoods[parsed.Mood] {
		m := parsed.Mood
		res.Mood = &m
	}
	if dreams.ValidTypes[parsed.Type] {
		t := parsed.Type
		res.Type = &t
	}
	if dreams.ValidThemes[parsed.Theme] {
		th := parsed.Theme
		res.Theme = &th
	}
	luc := roundTo5(parsed.Lucidity)
	viv := roundTo5(parsed.Vividness)
	res.Lucidity = &luc
	res.Vividness = &viv
	if parsed.RecurringHint {
		r := true
		res.Recurring = &r
	}

	// Build structured interpretation
	symMeanings := make([]dreams.SymbolMeaning, 0, len(parsed.SymbolMeanings))
	for _, sm := range parsed.SymbolMeanings {
		if strings.TrimSpace(sm.Symbol) != "" && strings.TrimSpace(sm.Meaning) != "" {
			symMeanings = append(symMeanings, dreams.SymbolMeaning{
				Symbol:  strings.TrimSpace(sm.Symbol),
				Meaning: strings.TrimSpace(sm.Meaning),
			})
		}
	}
	charRoles := make([]dreams.CharacterRole, 0, len(parsed.CharacterRoles))
	for _, cr := range parsed.CharacterRoles {
		if strings.TrimSpace(cr.Name) != "" {
			charRoles = append(charRoles, dreams.CharacterRole{
				Name:        strings.TrimSpace(cr.Name),
				RoleInDream: strings.TrimSpace(cr.RoleInDream),
				Meaning:     strings.TrimSpace(cr.Meaning),
			})
		}
	}

	res.Interpretation = &dreams.DreamInterpretation{
		Summary:            strings.TrimSpace(parsed.Summary),
		Meaning:            strings.TrimSpace(parsed.Meaning),
		SymbolMeanings:     symMeanings,
		CharacterRoles:     charRoles,
		EmotionalContext:   strings.TrimSpace(parsed.EmotionalContext),
		ReflectionQuestion: strings.TrimSpace(parsed.ReflectionQ),
		Model:              c.cfg.AIModelAnalysis,
		GeneratedAt:        time.Now().UTC().Format(time.RFC3339),
	}

	// Deduplicated elements (max 4 per kind)
	seen := map[string]bool{}
	addElements := func(names []string, kind string) {
		count := 0
		for _, n := range names {
			clean := strings.TrimSpace(n)
			norm := dreams.NormalizeText(clean)
			key := kind + ":" + norm
			if clean == "" || seen[key] || count >= 4 {
				continue
			}
			seen[key] = true
			count++
			res.Elements = append(res.Elements, dreams.DreamElement{
				ID:   uuid.NewString(),
				Name: clean,
				Kind: kind,
			})
		}
	}
	addElements(parsed.Elements.Symbols, "symbol")
	addElements(parsed.Elements.Places, "place")
	addElements(parsed.Elements.Characters, "character")

	// Validate character matches strictly against knownCharacters
	seenMatch := map[string]bool{}
	for _, m := range parsed.CharacterMatches {
		profile, exists := knownByID[m.CandidateID]
		if !exists || seenMatch[profile.ID] || m.Confidence < 0.50 {
			continue
		}
		seenMatch[profile.ID] = true
		mention := strings.TrimSpace(m.Mention)
		role := strings.TrimSpace(m.RoleInDream)
		reason := strings.TrimSpace(m.Reason)
		match := dreams.CharacterMatch{
			DreamID:       dream.ID,
			CandidateID:   profile.ID,
			CandidateName: profile.Name,
			Confidence:    math.Round(m.Confidence*100) / 100,
		}
		if mention != "" {
			match.Mention = &mention
		}
		if role != "" {
			match.RoleInDream = &role
		}
		if reason != "" {
			match.Reason = &reason
		}
		res.Matches = append(res.Matches, match)
	}

	return res, nil
}

func roundTo5(v int) int {
	if v < 0 {
		return 0
	}
	if v > 100 {
		return 100
	}
	return int(math.Round(float64(v)/5.0)) * 5
}

func deref(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}
