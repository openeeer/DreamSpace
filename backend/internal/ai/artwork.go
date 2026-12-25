package ai

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"image"
	_ "image/gif"
	"image/jpeg"
	_ "image/png"
	"os"
	"path/filepath"
	"strings"

	"dreamspace/backend/internal/dreams"

	"github.com/google/uuid"
	"golang.org/x/image/draw"
	_ "golang.org/x/image/webp"
)

// Exact DreamSpace art direction suffix from docs/ASSET_PROMPTS.md so every
// AI-generated cover looks indistinguishable in style from the handcrafted set.
const dreamSpaceCoverStyleSuffix = `Premium cinematic dreamscape illustration for DreamSpace, sophisticated storybook realism, deep midnight blue and indigo palette, restrained lavender rim lighting, subtle warm moonlit gold, soft volumetric clouds, elegant atmospheric depth, detailed focal subject with calm low-detail negative space, consistent art direction, polished fantasy editorial artwork. No typography, no letters, no logos, no watermark, no UI, no borders, no phone mockup, no excessive bloom, no neon cyberpunk, no cartoon emoji style. Horizontal 4:3 composition.`

const coverSceneSystemPrompt = `You are the Art Director for DreamSpace, an atmospheric dream journal app.
Given a dream's title, description, mood, and key symbols, write ONE cohesive visual scene description in English (2–3 sentences, max 85 words) for generating the dream's cover artwork.

MANDATORY COMPOSITION RULES (never break these):
1. Place the main symbolic focal subject in the RIGHT HALF of the frame (around 65–75% of the image width).
2. Keep the LEFT THIRD dark midnight-indigo mist with very low detail and uncluttered negative space (used for white title overlay).
3. Ensure the main focal subject forms a clear, graceful silhouette that remains recognizable inside a small circular crop.
4. Depict the actual content and central objects/places of THIS dream poetically and cinematically — never add text, readable signs, modern phones, gore, or explicit horror.
5. Keep lighting calm and dreamy: midnight blue, deep indigo, soft lavender mist, sparse warm moonlit gold accents.

Return ONLY valid JSON: {"scene": "..."}`

type GeneratedCover struct {
	CoverID     string
	ArtworkKey  string // "cover:<id>"
	FilePath    string
	ThumbPath   string
	ContentType string
	PromptUsed  string
	ETag        string
	SizeBytes   int64
}

// GenerateDreamCover builds a DreamSpace-style prompt directly from the dream's
// text and mood (so it can run in parallel with text analysis), generates the
// artwork through Vercel AI Gateway, and writes optimized 4:3 full + thumb JPEGs.
func (c *Client) GenerateDreamCover(ctx context.Context, dream dreams.Dream, analysis *dreams.AIProcessingResult) (GeneratedCover, error) {
	scenePrompt, err := c.buildCoverScenePrompt(ctx, dream, analysis)
	if err != nil {
		return GeneratedCover{}, err
	}
	fullPrompt := strings.TrimSpace(scenePrompt) + "\n" + dreamSpaceCoverStyleSuffix

	rawImg, err := c.GenerateImageBytes(ctx, fullPrompt)
	if err != nil {
		return GeneratedCover{}, err
	}

	srcImg, _, err := image.Decode(bytes.NewReader(rawImg))
	if err != nil {
		return GeneratedCover{}, fmt.Errorf("decode generated cover image: %w", err)
	}

	// Crop cleanly to 4:3 preserving right-weighted focal subject, then resize.
	cropped := cropTo4x3(srcImg)
	fullJPEG, err := resizeAndEncodeJPEG(cropped, 1200, 900, 84)
	if err != nil {
		return GeneratedCover{}, err
	}
	thumbJPEG, err := resizeAndEncodeJPEG(cropped, 400, 300, 78)
	if err != nil {
		return GeneratedCover{}, err
	}

	coverID := uuid.NewString()
	filePath := filepath.Join(c.cfg.CoversDir, coverID+".jpg")
	thumbPath := filepath.Join(c.cfg.CoversDir, coverID+"_thumb.jpg")

	if err := os.WriteFile(filePath, fullJPEG, 0o644); err != nil {
		return GeneratedCover{}, fmt.Errorf("write cover file: %w", err)
	}
	if err := os.WriteFile(thumbPath, thumbJPEG, 0o644); err != nil {
		_ = os.Remove(filePath)
		return GeneratedCover{}, fmt.Errorf("write cover thumb: %w", err)
	}

	sum := sha256.Sum256(fullJPEG)
	etag := `"` + hex.EncodeToString(sum[:12]) + `"`

	return GeneratedCover{
		CoverID:     coverID,
		ArtworkKey:  "cover:" + coverID,
		FilePath:    filePath,
		ThumbPath:   thumbPath,
		ContentType: "image/jpeg",
		PromptUsed:  fullPrompt,
		ETag:        etag,
		SizeBytes:   int64(len(fullJPEG)),
	}, nil
}

func (c *Client) buildCoverScenePrompt(ctx context.Context, dream dreams.Dream, analysis *dreams.AIProcessingResult) (string, error) {
	symbols := make([]string, 0, 6)
	if analysis != nil {
		for _, el := range analysis.Elements {
			if el.Kind == "symbol" || el.Kind == "place" {
				symbols = append(symbols, el.Name)
			}
		}
	} else {
		for _, el := range dream.Elements {
			if el.Kind == "symbol" || el.Kind == "place" {
				symbols = append(symbols, el.Name)
			}
		}
	}
	mood := ""
	if analysis != nil && analysis.Mood != nil {
		mood = *analysis.Mood
	} else if dream.Mood != nil {
		mood = *dream.Mood
	}
	title := dream.Title
	if analysis != nil && analysis.SuggestedTitle != nil && *analysis.SuggestedTitle != "" {
		title = *analysis.SuggestedTitle
	}
	summary := ""
	if analysis != nil && analysis.Interpretation != nil {
		summary = analysis.Interpretation.Summary
	}

	payload, _ := json.Marshal(map[string]any{
		"title":       title,
		"summary":     summary,
		"description": truncate(dream.Description, 900),
		"mood":        mood,
		"symbols":     symbols,
	})
	seed := DeterministicSeed("cover:" + string(payload))

	schema := map[string]any{
		"type":                 "object",
		"additionalProperties": false,
		"required":             []string{"scene"},
		"properties": map[string]any{
			"scene": map[string]any{"type": "string"},
		},
	}

	raw, err := c.ChatJSON(ctx, c.cfg.AIModelArtPrompt, coverSceneSystemPrompt, string(payload), seed, schema)
	if err != nil {
		return "", err
	}
	var out struct {
		Scene string `json:"scene"`
	}
	if err := json.Unmarshal([]byte(raw), &out); err != nil || strings.TrimSpace(out.Scene) == "" {
		return "", fmt.Errorf("invalid scene prompt response")
	}
	return strings.TrimSpace(out.Scene), nil
}

func cropTo4x3(src image.Image) image.Image {
	b := src.Bounds()
	w, h := b.Dx(), b.Dy()
	if w <= 0 || h <= 0 {
		return src
	}
	targetW := w
	targetH := h
	if w*3 > h*4 {
		targetW = (h * 4) / 3
	} else if w*3 < h*4 {
		targetH = (w * 3) / 4
	}
	if targetW == w && targetH == h {
		return src
	}
	x0 := b.Min.X + (w-targetW)/2
	y0 := b.Min.Y + (h-targetH)/2
	rect := image.Rect(0, 0, targetW, targetH)
	dst := image.NewRGBA(rect)
	draw.Copy(dst, image.Point{}, src, image.Rect(x0, y0, x0+targetW, y0+targetH), draw.Src, nil)
	return dst
}

func resizeAndEncodeJPEG(src image.Image, w, h, quality int) ([]byte, error) {
	dst := image.NewRGBA(image.Rect(0, 0, w, h))
	draw.CatmullRom.Scale(dst, dst.Bounds(), src, src.Bounds(), draw.Over, nil)
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, dst, &jpeg.Options{Quality: quality}); err != nil {
		return nil, err
	}
	return buf.Bytes(), nil
}
