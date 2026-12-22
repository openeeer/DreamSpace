package config

import (
	"bufio"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

type Config struct {
	Port            string
	BaseURL         string
	DataDir         string
	DBPath          string
	CoversDir       string
	AudioDir        string
	JWTSecret       string
	AccessTokenTTL  time.Duration
	RefreshTokenTTL time.Duration

	AIGatewayBaseURL string
	AIGatewayAPIKey  string
	AIAudioMode      string // "transcribe" or "chat_audio"
	AIModelAudio     string
	AIModelAnalysis  string
	AIModelArtPrompt string
	AIImageMode      string // "images" or "chat_image"
	AIModelImage     string
	AIImageQuality   string // "low" | "medium" | "high"
	AIImageSize      string // e.g. "1024x1024" (lowest cost), "1536x1024"
	AITemperature    float64

	AIWorkers  int
	MaxAudioMB int64
	CORSOrigin string
}

// Load reads optional .env file (without overriding existing env vars) and returns Config.
func Load(envFile string) (Config, error) {
	if envFile != "" {
		_ = loadDotEnv(envFile)
	} else {
		_ = loadDotEnv(".env")
	}

	dataDir := getEnv("DATA_DIR", "./data")
	dbPath := getEnv("DB_PATH", filepath.Join(dataDir, "dreamspace.db"))
	analysisModel := getEnv("AI_MODEL_ANALYSIS", "deepseek/deepseek-v4.1-flash-1214")

	cfg := Config{
		Port:             getEnv("PORT", "8080"),
		BaseURL:          strings.TrimRight(getEnv("BASE_URL", "https://openeeer.space"), "/"),
		DataDir:          dataDir,
		DBPath:           dbPath,
		CoversDir:        filepath.Join(dataDir, "covers"),
		AudioDir:         filepath.Join(dataDir, "audio_tmp"),
		JWTSecret:        getEnv("JWT_SECRET", "dev-insecure-dreamspace-secret-change-in-production"),
		AccessTokenTTL:   getDuration("ACCESS_TOKEN_TTL", 15*time.Minute),
		RefreshTokenTTL:  getDuration("REFRESH_TOKEN_TTL", 30*24*time.Hour),
		AIGatewayBaseURL: strings.TrimRight(getEnv("AI_GATEWAY_BASE_URL", "https://ai-gateway.vercel.sh/v1"), "/"),
		AIGatewayAPIKey:  strings.TrimSpace(os.Getenv("AI_GATEWAY_API_KEY")),
		AIAudioMode:      strings.ToLower(getEnv("AI_AUDIO_MODE", "transcribe")),
		AIModelAudio:     getEnv("AI_MODEL_AUDIO", "microsoft/mai-transcribe-2.5"),
		AIModelAnalysis:  analysisModel,
		AIModelArtPrompt: getEnv("AI_MODEL_ART_PROMPT", analysisModel),
		AIImageMode:      strings.ToLower(getEnv("AI_IMAGE_MODE", "images")),
		AIModelImage:     getEnv("AI_MODEL_IMAGE", "openai/gpt-image-2.6-flare"),
		AIImageQuality:   strings.ToLower(getEnv("AI_IMAGE_QUALITY", "low")),
		AIImageSize:      getEnv("AI_IMAGE_SIZE", "1024x1024"),
		AITemperature:    getFloat("AI_TEMPERATURE", 0.1),
		AIWorkers:        getInt("AI_WORKERS", 3),
		MaxAudioMB:       int64(getInt("MAX_AUDIO_MB", 15)),
		CORSOrigin:       getEnv("CORS_ORIGINS", "*"),
	}

	if cfg.AIWorkers < 1 {
		cfg.AIWorkers = 1
	}
	if cfg.MaxAudioMB < 1 {
		cfg.MaxAudioMB = 15
	}
	if len(cfg.JWTSecret) < 16 {
		return cfg, fmt.Errorf("JWT_SECRET must be at least 16 characters")
	}

	for _, dir := range []string{cfg.DataDir, filepath.Dir(cfg.DBPath), cfg.CoversDir, cfg.AudioDir} {
		if err := os.MkdirAll(dir, 0o755); err != nil {
			return cfg, fmt.Errorf("create dir %s: %w", dir, err)
		}
	}

	return cfg, nil
}

func loadDotEnv(path string) error {
	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()

	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		k = strings.TrimSpace(k)
		v = strings.TrimSpace(v)
		v = strings.Trim(v, `"'`)
		if k != "" && os.Getenv(k) == "" {
			_ = os.Setenv(k, v)
		}
	}
	return scanner.Err()
}

func getEnv(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

func getInt(key string, fallback int) int {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			return n
		}
	}
	return fallback
}

func getFloat(key string, fallback float64) float64 {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		if n, err := strconv.ParseFloat(v, 64); err == nil {
			return n
		}
	}
	return fallback
}

func getDuration(key string, fallback time.Duration) time.Duration {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		if d, err := time.ParseDuration(v); err == nil {
			return d
		}
	}
	return fallback
}
