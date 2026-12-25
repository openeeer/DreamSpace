package dreams

import "strings"

type SymbolMeaning struct {
	Symbol  string `json:"symbol"`
	Meaning string `json:"meaning"`
}

type CharacterRole struct {
	Name        string `json:"name"`
	RoleInDream string `json:"roleInDream"`
	Meaning     string `json:"meaning"`
}

type DreamInterpretation struct {
	Summary            string          `json:"summary"`
	Meaning            string          `json:"meaning"`
	SymbolMeanings     []SymbolMeaning `json:"symbolMeanings"`
	CharacterRoles     []CharacterRole `json:"characterRoles,omitempty"`
	EmotionalContext   string          `json:"emotionalContext,omitempty"`
	ReflectionQuestion string          `json:"reflectionQuestion,omitempty"`
	Model              string          `json:"model,omitempty"`
	GeneratedAt        string          `json:"generatedAt,omitempty"`
}

type DreamElement struct {
	ID        string  `json:"id"`
	Name      string  `json:"name"`
	Kind      string  `json:"kind"` // symbol | character | place
	UpdatedAt string  `json:"updatedAt,omitempty"`
	DeletedAt *string `json:"deletedAt,omitempty"`
}

type Dream struct {
	ID               string               `json:"id"`
	Title            string               `json:"title"`
	Description      string               `json:"description"`
	Date             string               `json:"date"` // YYYY-MM-DD
	CreatedAt        string               `json:"createdAt"`
	UpdatedAt        string               `json:"updatedAt"`
	Mood             *string              `json:"mood,omitempty"`
	Type             string               `json:"type"`
	Recurring        bool                 `json:"recurring"`
	Lucidity         *int                 `json:"lucidity,omitempty"`
	Vividness        *int                 `json:"vividness,omitempty"`
	Theme            *string              `json:"theme,omitempty"`
	Elements         []DreamElement       `json:"elements"`
	Favorite         bool                 `json:"favorite"`
	Artwork          string               `json:"artwork"`
	Demo             bool                 `json:"demo"`
	Source           string               `json:"source"` // typed | dictated
	Status           *string              `json:"status,omitempty"`
	BedtimeTags      []string             `json:"bedtimeTags"`
	AISuggested      bool                 `json:"aiSuggested"`
	UserEditedFields []string             `json:"userEditedFields,omitempty"`
	Interpretation   *DreamInterpretation `json:"interpretation,omitempty"`
	DeletedAt        *string              `json:"deletedAt,omitempty"`
	SyncVersion      int64                `json:"syncVersion,omitempty"`
}

type DreamCharacter struct {
	ID          string  `json:"id"`
	Name        string  `json:"name"`
	Relation    *string `json:"relation,omitempty"`
	Notes       *string `json:"notes,omitempty"`
	CreatedAt   string  `json:"createdAt"`
	UpdatedAt   *string `json:"updatedAt,omitempty"`
	DeletedAt   *string `json:"deletedAt,omitempty"`
	SyncVersion int64   `json:"syncVersion,omitempty"`
}

type CharacterMatch struct {
	DreamID       string  `json:"dreamId"`
	CandidateID   string  `json:"candidateId"`
	CandidateName string  `json:"candidateName"`
	Mention       *string `json:"mention,omitempty"`
	RoleInDream   *string `json:"roleInDream,omitempty"`
	Reason        *string `json:"reason,omitempty"`
	Confidence    float64 `json:"confidence"`
	Resolved      *bool   `json:"resolved,omitempty"`
	UpdatedAt     string  `json:"updatedAt,omitempty"`
	SyncVersion   int64   `json:"syncVersion,omitempty"`
}

type PreferenceItem struct {
	Key       string `json:"key"`
	Value     string `json:"value"`
	UpdatedAt string `json:"updatedAt,omitempty"`
}

type SyncPushRequest struct {
	Dreams      []Dream          `json:"dreams,omitempty"`
	Elements    []DreamElement   `json:"elements,omitempty"`
	Characters  []DreamCharacter `json:"characters,omitempty"`
	Matches     []CharacterMatch `json:"matches,omitempty"`
	Preferences []PreferenceItem `json:"preferences,omitempty"`
}

type SyncPushResponse struct {
	ServerSyncVersion int64 `json:"serverSyncVersion"`
	Applied           struct {
		Dreams      int `json:"dreams"`
		Elements    int `json:"elements"`
		Characters  int `json:"characters"`
		Matches     int `json:"matches"`
		Preferences int `json:"preferences"`
	} `json:"applied"`
}

type SyncPullResponse struct {
	ServerSyncVersion int64            `json:"serverSyncVersion"`
	HasMore           bool             `json:"hasMore"`
	Dreams            []Dream          `json:"dreams"`
	Elements          []DreamElement   `json:"elements"`
	Characters        []DreamCharacter `json:"characters"`
	Matches           []CharacterMatch `json:"matches"`
	Preferences       []PreferenceItem `json:"preferences"`
}

type AIProcessingResult struct {
	Transcript     *string
	SuggestedTitle *string
	Mood           *string
	Type           *string
	Theme          *string
	Lucidity       *int
	Vividness      *int
	Recurring      *bool
	Artwork        *string
	Elements       []DreamElement
	NewCharacters  []DreamCharacter
	Matches        []CharacterMatch
	Interpretation *DreamInterpretation
	AnalysisHash   string
	TargetStatus   string // "running" for incremental partial saves, "done" when all stages finish
}

func NormalizeText(s string) string {
	return strings.Join(strings.Fields(strings.ToLower(strings.TrimSpace(s))), " ")
}

var ValidMoods = map[string]bool{
	"calm": true, "happy": true, "sad": true, "scary": true,
	"strange": true, "romantic": true, "mysterious": true,
	"anxious": true, "peaceful": true,
}

var ValidTypes = map[string]bool{
	"normal": true, "nightmare": true, "lucid": true, "falseAwakening": true,
}

var ValidThemes = map[string]bool{
	"fantasy": true, "nature": true, "adventure": true,
	"everyday": true, "relationships": true, "surreal": true,
}

var ValidElementKinds = map[string]bool{
	"symbol": true, "character": true, "place": true,
}

var SyncablePreferenceKeys = map[string]bool{
	"language": true, "reminder": true, "hour": true, "minute": true,
	"haptics": true, "animations": true, "serverProcessing": true, "theme": true,
}
