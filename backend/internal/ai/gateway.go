package ai

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"path/filepath"
	"strings"
	"time"

	"dreamspace/backend/internal/config"
)

var ErrAINotConfigured = errors.New("AI_GATEWAY_API_KEY is not configured")

type Client struct {
	cfg  config.Config
	http *http.Client
}

func NewClient(cfg config.Config) *Client {
	return &Client{
		cfg: cfg,
		http: &http.Client{
			Timeout: 120 * time.Second,
		},
	}
}

func (c *Client) Configured() bool {
	return strings.TrimSpace(c.cfg.AIGatewayAPIKey) != ""
}

type chatMessage struct {
	Role    string `json:"role"`
	Content any    `json:"content"`
}

type chatRequest struct {
	Model          string          `json:"model"`
	Messages       []chatMessage   `json:"messages"`
	Temperature    *float64        `json:"temperature,omitempty"`
	Seed           *int64          `json:"seed,omitempty"`
	ResponseFormat map[string]any  `json:"response_format,omitempty"`
	Modalities     []string        `json:"modalities,omitempty"`
}

type chatResponse struct {
	Choices []struct {
		Message struct {
			Content any `json:"content"`
			Images  []struct {
				ImageURL struct {
					URL string `json:"url"`
				} `json:"image_url"`
			} `json:"images,omitempty"`
		} `json:"message"`
	} `json:"choices"`
	Error *struct {
		Message string `json:"message"`
	} `json:"error,omitempty"`
}

func (c *Client) ChatJSON(ctx context.Context, model, systemPrompt, userPrompt string, seed int64, schema map[string]any) (string, error) {
	if !c.Configured() {
		return "", ErrAINotConfigured
	}
	temp := c.cfg.AITemperature
	reqBody := chatRequest{
		Model: model,
		Messages: []chatMessage{
			{Role: "system", Content: systemPrompt},
			{Role: "user", Content: userPrompt},
		},
		Temperature: &temp,
		Seed:        &seed,
	}
	if schema != nil {
		reqBody.ResponseFormat = map[string]any{
			"type": "json_schema",
			"json_schema": map[string]any{
				"name":   "dreamspace_response",
				"strict": true,
				"schema": schema,
			},
		}
	} else {
		reqBody.ResponseFormat = map[string]any{"type": "json_object"}
	}

	raw, status, err := c.doJSON(ctx, "/chat/completions", reqBody)
	if err != nil {
		return "", err
	}
	// Some models via gateway reject strict json_schema; fall back smoothly to json_object.
	if status == http.StatusBadRequest && schema != nil {
		reqBody.ResponseFormat = map[string]any{"type": "json_object"}
		raw, status, err = c.doJSON(ctx, "/chat/completions", reqBody)
		if err != nil {
			return "", err
		}
	}
	if status < 200 || status >= 300 {
		return "", fmt.Errorf("ai chat status %d: %s", status, truncate(string(raw), 400))
	}

	var parsed chatResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return "", fmt.Errorf("decode chat response: %w", err)
	}
	if parsed.Error != nil && parsed.Error.Message != "" {
		return "", errors.New(parsed.Error.Message)
	}
	if len(parsed.Choices) == 0 {
		return "", errors.New("ai returned empty choices")
	}
	text := extractMessageText(parsed.Choices[0].Message.Content)
	return extractJSONPayload(text), nil
}

// Transcribe converts voice audio bytes into clean text via Vercel AI Gateway.
// Supports:
//   - AI_AUDIO_MODE=transcribe: Vercel AI Gateway /v4/ai/transcription-model (with OpenAI /audio/transcriptions fallback)
//   - AI_AUDIO_MODE=chat_audio: multimodal /chat/completions with input_audio
func (c *Client) Transcribe(ctx context.Context, audioBytes []byte, filename, mimeType, locale string) (string, error) {
	if !c.Configured() {
		return "", ErrAINotConfigured
	}
	if c.cfg.AIAudioMode == "chat_audio" {
		return c.transcribeViaChatAudio(ctx, audioBytes, filename, mimeType, locale)
	}
	if strings.Contains(c.cfg.AIGatewayBaseURL, "vercel.sh") {
		return c.transcribeViaVercelV4(ctx, audioBytes, filename, mimeType)
	}
	return c.transcribeViaMultipart(ctx, audioBytes, filename, locale)
}

func (c *Client) transcribeViaVercelV4(ctx context.Context, audioBytes []byte, filename, mimeType string) (string, error) {
	mediaType := normalizeAudioMediaType(filename, mimeType)
	gatewayRoot := strings.TrimSuffix(c.cfg.AIGatewayBaseURL, "/v1")
	endpoint := gatewayRoot + "/v4/ai/transcription-model"

	payload, err := json.Marshal(map[string]any{
		"audio":     base64.StdEncoding.EncodeToString(audioBytes),
		"mediaType": mediaType,
	})
	if err != nil {
		return "", err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return "", err
	}
	req.Header.Set("Authorization", "Bearer "+c.cfg.AIGatewayAPIKey)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("ai-gateway-protocol-version", "0.0.1")
	req.Header.Set("ai-transcription-model-specification-version", "4")
	req.Header.Set("ai-model-id", c.cfg.AIModelAudio)

	resp, err := c.http.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("ai transcribe v4 status %d: %s", resp.StatusCode, truncate(string(raw), 400))
	}

	var out struct {
		Text string `json:"text"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		return "", fmt.Errorf("decode v4 transcription: %w", err)
	}
	return strings.TrimSpace(out.Text), nil
}

func normalizeAudioMediaType(filename, mimeType string) string {
	ext := strings.ToLower(strings.TrimPrefix(filepath.Ext(filename), "."))
	switch ext {
	case "m4a", "mp4":
		return "audio/mp4"
	case "mp3":
		return "audio/mpeg"
	case "wav":
		return "audio/wav"
	case "ogg", "oga":
		return "audio/ogg"
	case "webm":
		return "audio/webm"
	case "flac":
		return "audio/flac"
	}
	if strings.HasPrefix(mimeType, "audio/") {
		return mimeType
	}
	return "audio/mp4"
}

func (c *Client) transcribeViaMultipart(ctx context.Context, audioBytes []byte, filename, locale string) (string, error) {
	var body bytes.Buffer
	mw := multipart.NewWriter(&body)

	if filename == "" {
		filename = "dream.m4a"
	}
	part, err := mw.CreateFormFile("file", filepath.Base(filename))
	if err != nil {
		return "", err
	}
	if _, err := part.Write(audioBytes); err != nil {
		return "", err
	}
	_ = mw.WriteField("model", c.cfg.AIModelAudio)
	if locale == "ru" || locale == "en" {
		_ = mw.WriteField("language", locale)
	}
	_ = mw.WriteField("response_format", "json")
	if err := mw.Close(); err != nil {
		return "", err
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.cfg.AIGatewayBaseURL+"/audio/transcriptions", &body)
	if err != nil {
		return "", err
	}
	req.Header.Set("Authorization", "Bearer "+c.cfg.AIGatewayAPIKey)
	req.Header.Set("Content-Type", mw.FormDataContentType())

	resp, err := c.http.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("ai transcribe status %d: %s", resp.StatusCode, truncate(string(raw), 400))
	}

	var out struct {
		Text string `json:"text"`
	}
	if err := json.Unmarshal(raw, &out); err != nil {
		// Some gateways return plain text
		trimmed := strings.TrimSpace(string(raw))
		if trimmed != "" {
			return trimmed, nil
		}
		return "", fmt.Errorf("decode transcription: %w", err)
	}
	return strings.TrimSpace(out.Text), nil
}

func (c *Client) transcribeViaChatAudio(ctx context.Context, audioBytes []byte, filename, mimeType, locale string) (string, error) {
	format := "m4a"
	ext := strings.ToLower(strings.TrimPrefix(filepath.Ext(filename), "."))
	switch {
	case ext == "mp3" || strings.Contains(mimeType, "mpeg"):
		format = "mp3"
	case ext == "wav" || strings.Contains(mimeType, "wav"):
		format = "wav"
	case ext == "ogg" || strings.Contains(mimeType, "ogg"):
		format = "ogg"
	case ext == "mp4" || ext == "m4a" || strings.Contains(mimeType, "mp4") || strings.Contains(mimeType, "aac"):
		format = "m4a"
	}

	instruction := "Transcribe the user's spoken dream verbatim with natural punctuation. Keep the dreamer's voice and wording. Do not add commentary or timestamps. Return ONLY the transcript text."
	if locale == "ru" {
		instruction = "Точно расшифруй голосовую запись сна пользователя с аккуратной пунктуацией. Сохрани стиль и слова сновидца, убери только явные запинки и паузы. Не добавляй комментарии и таймкоды. Верни ТОЛЬКО текст сна."
	}

	temp := 0.0
	reqBody := chatRequest{
		Model:       c.cfg.AIModelAudio,
		Temperature: &temp,
		Messages: []chatMessage{
			{
				Role: "user",
				Content: []map[string]any{
					{"type": "text", "text": instruction},
					{
						"type": "input_audio",
						"input_audio": map[string]any{
							"data":   base64.StdEncoding.EncodeToString(audioBytes),
							"format": format,
						},
					},
				},
			},
		},
	}

	raw, status, err := c.doJSON(ctx, "/chat/completions", reqBody)
	if err != nil {
		return "", err
	}
	if status < 200 || status >= 300 {
		return "", fmt.Errorf("ai chat_audio status %d: %s", status, truncate(string(raw), 400))
	}
	var parsed chatResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return "", err
	}
	if len(parsed.Choices) == 0 {
		return "", errors.New("empty transcription response")
	}
	return strings.TrimSpace(extractMessageText(parsed.Choices[0].Message.Content)), nil
}

// GenerateImageBytes requests an image from Vercel AI Gateway and returns raw image bytes.
// Supports both AI_IMAGE_MODE=images (/images/generations) and AI_IMAGE_MODE=chat_image (multimodal chat).
func (c *Client) GenerateImageBytes(ctx context.Context, prompt string) ([]byte, error) {
	if !c.Configured() {
		return nil, ErrAINotConfigured
	}
	if c.cfg.AIImageMode == "chat_image" {
		return c.generateImageViaChat(ctx, prompt)
	}
	return c.generateImageViaImagesEndpoint(ctx, prompt)
}

func (c *Client) generateImageViaImagesEndpoint(ctx context.Context, prompt string) ([]byte, error) {
	size := c.cfg.AIImageSize
	if size == "" {
		size = "1024x1024"
	}
	quality := c.cfg.AIImageQuality
	if quality == "" {
		quality = "low"
	}
	reqBody := map[string]any{
		"model":           c.cfg.AIModelImage,
		"prompt":          prompt,
		"n":               1,
		"size":            size,
		"quality":         quality,
		"output_format":   "jpeg",
		"response_format": "b64_json",
	}
	raw, status, err := c.doJSON(ctx, "/images/generations", reqBody)
	if err != nil {
		return nil, err
	}
	// Retry without output_format/response_format if provider rejects optional params,
	// while keeping low quality & compact size for cost control.
	if status == http.StatusBadRequest {
		reqBody = map[string]any{
			"model":   c.cfg.AIModelImage,
			"prompt":  prompt,
			"n":       1,
			"size":    size,
			"quality": quality,
		}
		raw, status, err = c.doJSON(ctx, "/images/generations", reqBody)
		if err != nil {
			return nil, err
		}
	}
	if status == http.StatusBadRequest {
		reqBody = map[string]any{
			"model":  c.cfg.AIModelImage,
			"prompt": prompt,
			"n":      1,
			"size":   size,
		}
		raw, status, err = c.doJSON(ctx, "/images/generations", reqBody)
		if err != nil {
			return nil, err
		}
	}
	if status < 200 || status >= 300 {
		return nil, fmt.Errorf("ai image status %d: %s", status, truncate(string(raw), 400))
	}

	var parsed struct {
		Data []struct {
			B64JSON string `json:"b64_json"`
			URL     string `json:"url"`
		} `json:"data"`
	}
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return nil, fmt.Errorf("decode image response: %w", err)
	}
	if len(parsed.Data) == 0 {
		return nil, errors.New("ai returned no image data")
	}
	if parsed.Data[0].B64JSON != "" {
		return decodeBase64Image(parsed.Data[0].B64JSON)
	}
	if parsed.Data[0].URL != "" {
		return c.downloadURL(ctx, parsed.Data[0].URL)
	}
	return nil, errors.New("ai image item missing b64_json and url")
}

func (c *Client) generateImageViaChat(ctx context.Context, prompt string) ([]byte, error) {
	reqBody := chatRequest{
		Model:      c.cfg.AIModelImage,
		Modalities: []string{"image", "text"},
		Messages: []chatMessage{
			{Role: "user", Content: prompt},
		},
	}
	raw, status, err := c.doJSON(ctx, "/chat/completions", reqBody)
	if err != nil {
		return nil, err
	}
	if status < 200 || status >= 300 {
		return nil, fmt.Errorf("ai chat_image status %d: %s", status, truncate(string(raw), 400))
	}
	var parsed chatResponse
	if err := json.Unmarshal(raw, &parsed); err != nil {
		return nil, err
	}
	if len(parsed.Choices) == 0 {
		return nil, errors.New("empty chat_image response")
	}
	msg := parsed.Choices[0].Message
	if len(msg.Images) > 0 && msg.Images[0].ImageURL.URL != "" {
		return c.resolveImageURLOrDataURI(ctx, msg.Images[0].ImageURL.URL)
	}
	// Check multimodal content parts
	if parts, ok := msg.Content.([]any); ok {
		for _, p := range parts {
			m, ok := p.(map[string]any)
			if !ok {
				continue
			}
			if iu, ok := m["image_url"].(map[string]any); ok {
				if u, ok := iu["url"].(string); ok && u != "" {
					return c.resolveImageURLOrDataURI(ctx, u)
				}
			}
		}
	}
	return nil, errors.New("chat_image response contained no image payload")
}

func (c *Client) resolveImageURLOrDataURI(ctx context.Context, val string) ([]byte, error) {
	if strings.HasPrefix(val, "data:") {
		_, b64, ok := strings.Cut(val, ",")
		if !ok {
			return nil, errors.New("invalid data URI")
		}
		return decodeBase64Image(b64)
	}
	return c.downloadURL(ctx, val)
}

func (c *Client) downloadURL(ctx context.Context, rawURL string) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, err
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("download generated image status %d", resp.StatusCode)
	}
	return io.ReadAll(io.LimitReader(resp.Body, 25<<20))
}

func (c *Client) doJSON(ctx context.Context, path string, payload any) ([]byte, int, error) {
	b, err := json.Marshal(payload)
	if err != nil {
		return nil, 0, err
	}
	var lastErr error
	for attempt := 0; attempt < 3; attempt++ {
		req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.cfg.AIGatewayBaseURL+path, bytes.NewReader(b))
		if err != nil {
			return nil, 0, err
		}
		req.Header.Set("Authorization", "Bearer "+c.cfg.AIGatewayAPIKey)
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("Accept", "application/json")

		resp, err := c.http.Do(req)
		if err != nil {
			lastErr = err
			if attempt < 2 {
				select {
				case <-ctx.Done():
					return nil, 0, ctx.Err()
				case <-time.After(time.Duration(attempt+1) * 2 * time.Second):
				}
				continue
			}
			return nil, 0, lastErr
		}
		raw, readErr := io.ReadAll(io.LimitReader(resp.Body, 25<<20))
		_ = resp.Body.Close()
		if readErr != nil {
			return nil, resp.StatusCode, readErr
		}
		// Retry transient 429 / 5xx gateway errors
		if (resp.StatusCode == http.StatusTooManyRequests || resp.StatusCode >= 500) && attempt < 2 {
			select {
			case <-ctx.Done():
				return nil, resp.StatusCode, ctx.Err()
			case <-time.After(time.Duration(attempt+1) * 3 * time.Second):
			}
			continue
		}
		return raw, resp.StatusCode, nil
	}
	return nil, 0, lastErr
}

func decodeBase64Image(s string) ([]byte, error) {
	s = strings.TrimSpace(s)
	if idx := strings.Index(s, ","); idx != -1 && strings.HasPrefix(s, "data:") {
		s = s[idx+1:]
	}
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return base64.RawStdEncoding.DecodeString(s)
	}
	return b, nil
}

func extractMessageText(content any) string {
	switch v := content.(type) {
	case string:
		return v
	case []any:
		var sb strings.Builder
		for _, item := range v {
			if m, ok := item.(map[string]any); ok {
				if t, ok := m["text"].(string); ok {
					sb.WriteString(t)
				}
			}
		}
		return sb.String()
	default:
		return ""
	}
}

func extractJSONPayload(text string) string {
	t := strings.TrimSpace(text)
	if strings.HasPrefix(t, "```") {
		if idx := strings.Index(t, "\n"); idx != -1 {
			t = t[idx+1:]
		}
		t = strings.TrimSuffix(strings.TrimSpace(t), "```")
		t = strings.TrimSpace(t)
	}
	start := strings.Index(t, "{")
	end := strings.LastIndex(t, "}")
	if start >= 0 && end > start {
		return t[start : end+1]
	}
	return t
}

func DeterministicSeed(input string) int64 {
	sum := sha256.Sum256([]byte(input))
	u := binary.BigEndian.Uint64(sum[:8])
	return int64(u & 0x7fffffff)
}

func truncate(s string, max int) string {
	if len(s) <= max {
		return s
	}
	return s[:max] + "..."
}
