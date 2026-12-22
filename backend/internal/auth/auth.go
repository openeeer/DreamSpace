package auth

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net/mail"
	"os"
	"strings"
	"time"

	"dreamspace/backend/internal/config"
	"dreamspace/backend/internal/db"

	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
	"golang.org/x/crypto/argon2"
)

var (
	ErrInvalidEmail       = errors.New("invalid email address")
	ErrWeakPassword       = errors.New("password must be at least 8 characters")
	ErrEmailTaken         = errors.New("email already registered")
	ErrInvalidCredentials = errors.New("invalid email or password")
	ErrInvalidToken       = errors.New("invalid or expired token")
	ErrUserNotFound       = errors.New("user not found")
)

type User struct {
	ID          string `json:"id"`
	Email       string `json:"email"`
	DisplayName string `json:"displayName"`
	Locale      string `json:"locale"`
	CreatedAt   string `json:"createdAt"`
	UpdatedAt   string `json:"updatedAt"`
}

type TokenPair struct {
	AccessToken  string `json:"accessToken"`
	RefreshToken string `json:"refreshToken"`
	ExpiresIn    int64  `json:"expiresIn"`
	User         User   `json:"user"`
}

type Claims struct {
	UserID string `json:"uid"`
	Email  string `json:"email"`
	jwt.RegisteredClaims
}

type Service struct {
	store *db.Store
	cfg   config.Config
}

func NewService(store *db.Store, cfg config.Config) *Service {
	return &Service{store: store, cfg: cfg}
}

func (s *Service) Register(ctx context.Context, email, password, displayName, locale, deviceName string) (TokenPair, error) {
	normEmail, err := normalizeEmail(email)
	if err != nil {
		return TokenPair{}, err
	}
	if len(password) < 8 || len(password) > 128 {
		return TokenPair{}, ErrWeakPassword
	}
	displayName = strings.TrimSpace(displayName)
	if len(displayName) > 80 {
		displayName = displayName[:80]
	}
	locale = normalizeLocale(locale)

	hash, err := hashPassword(password)
	if err != nil {
		return TokenPair{}, err
	}

	now := time.Now().UTC().Format(time.RFC3339)
	user := User{
		ID:          uuid.NewString(),
		Email:       normEmail,
		DisplayName: displayName,
		Locale:      locale,
		CreatedAt:   now,
		UpdatedAt:   now,
	}

	var pair TokenPair
	err = s.store.WithWriteTx(ctx, func(tx *sql.Tx) error {
		var exists int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(1) FROM users WHERE email = ?`, normEmail).Scan(&exists); err != nil {
			return err
		}
		if exists > 0 {
			return ErrEmailTaken
		}
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO users(id, email, password_hash, display_name, locale, created_at, updated_at)
			 VALUES (?, ?, ?, ?, ?, ?, ?)`,
			user.ID, user.Email, hash, user.DisplayName, user.Locale, user.CreatedAt, user.UpdatedAt,
		); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO sync_counters(user_id, version) VALUES (?, 0)`, user.ID); err != nil {
			return err
		}
		p, err := s.issueTokensTx(ctx, tx, user, uuid.NewString(), deviceName)
		if err != nil {
			return err
		}
		pair = p
		return nil
	})
	return pair, err
}

func (s *Service) Login(ctx context.Context, email, password, deviceName string) (TokenPair, error) {
	normEmail, err := normalizeEmail(email)
	if err != nil {
		return TokenPair{}, ErrInvalidCredentials
	}
	var user User
	var storedHash string
	err = s.store.DB.QueryRowContext(ctx,
		`SELECT id, email, password_hash, display_name, locale, created_at, updated_at
		 FROM users WHERE email = ?`, normEmail,
	).Scan(&user.ID, &user.Email, &storedHash, &user.DisplayName, &user.Locale, &user.CreatedAt, &user.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		// Burn constant time so login does not leak user existence.
		_ = verifyPassword(password, "$argon2id$v=19$m=32768,t=2,p=2$AAAAAAAAAAAAAAAAAAAAAA$AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
		return TokenPair{}, ErrInvalidCredentials
	}
	if err != nil {
		return TokenPair{}, err
	}
	if !verifyPassword(password, storedHash) {
		return TokenPair{}, ErrInvalidCredentials
	}

	var pair TokenPair
	err = s.store.WithWriteTx(ctx, func(tx *sql.Tx) error {
		p, err := s.issueTokensTx(ctx, tx, user, uuid.NewString(), deviceName)
		if err != nil {
			return err
		}
		pair = p
		return nil
	})
	return pair, err
}

// Refresh validates and rotates the refresh token. Reuse of an already-revoked
// token revokes the entire token family.
func (s *Service) Refresh(ctx context.Context, rawRefresh, deviceName string) (TokenPair, error) {
	rawRefresh = strings.TrimSpace(rawRefresh)
	if rawRefresh == "" {
		return TokenPair{}, ErrInvalidToken
	}
	hash := hashToken(rawRefresh)
	now := time.Now().UTC()

	var pair TokenPair
	err := s.store.WithWriteTx(ctx, func(tx *sql.Tx) error {
		var id, userID, familyID, expiresAt string
		var revokedAt sql.NullString
		err := tx.QueryRowContext(ctx,
			`SELECT id, user_id, family_id, expires_at, revoked_at
			 FROM refresh_tokens WHERE token_hash = ?`, hash,
		).Scan(&id, &userID, &familyID, &expiresAt, &revokedAt)
		if errors.Is(err, sql.ErrNoRows) {
			return ErrInvalidToken
		}
		if err != nil {
			return err
		}
		if revokedAt.Valid {
			// Token reuse detected: revoke the entire family.
			_, _ = tx.ExecContext(ctx,
				`UPDATE refresh_tokens SET revoked_at = ? WHERE family_id = ? AND revoked_at IS NULL`,
				now.Format(time.RFC3339), familyID,
			)
			return ErrInvalidToken
		}
		exp, err := time.Parse(time.RFC3339, expiresAt)
		if err != nil || now.After(exp) {
			return ErrInvalidToken
		}
		if _, err := tx.ExecContext(ctx,
			`UPDATE refresh_tokens SET revoked_at = ? WHERE id = ?`,
			now.Format(time.RFC3339), id,
		); err != nil {
			return err
		}

		var user User
		if err := tx.QueryRowContext(ctx,
			`SELECT id, email, display_name, locale, created_at, updated_at FROM users WHERE id = ?`,
			userID,
		).Scan(&user.ID, &user.Email, &user.DisplayName, &user.Locale, &user.CreatedAt, &user.UpdatedAt); err != nil {
			return ErrInvalidToken
		}
		p, err := s.issueTokensTx(ctx, tx, user, familyID, deviceName)
		if err != nil {
			return err
		}
		pair = p
		return nil
	})
	return pair, err
}

func (s *Service) Logout(ctx context.Context, rawRefresh string) error {
	rawRefresh = strings.TrimSpace(rawRefresh)
	if rawRefresh == "" {
		return nil
	}
	hash := hashToken(rawRefresh)
	now := time.Now().UTC().Format(time.RFC3339)
	return s.store.WithWriteTx(ctx, func(tx *sql.Tx) error {
		_, err := tx.ExecContext(ctx,
			`UPDATE refresh_tokens SET revoked_at = ? WHERE token_hash = ? AND revoked_at IS NULL`,
			now, hash,
		)
		return err
	})
}

func (s *Service) GetUser(ctx context.Context, userID string) (User, error) {
	var u User
	err := s.store.DB.QueryRowContext(ctx,
		`SELECT id, email, display_name, locale, created_at, updated_at FROM users WHERE id = ?`,
		userID,
	).Scan(&u.ID, &u.Email, &u.DisplayName, &u.Locale, &u.CreatedAt, &u.UpdatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return User{}, ErrUserNotFound
	}
	return u, err
}

func (s *Service) UpdateProfile(ctx context.Context, userID string, displayName, locale *string) (User, error) {
	var updated User
	now := time.Now().UTC().Format(time.RFC3339)
	err := s.store.WithWriteTx(ctx, func(tx *sql.Tx) error {
		if err := tx.QueryRowContext(ctx,
			`SELECT id, email, display_name, locale, created_at, updated_at FROM users WHERE id = ?`,
			userID,
		).Scan(&updated.ID, &updated.Email, &updated.DisplayName, &updated.Locale, &updated.CreatedAt, &updated.UpdatedAt); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				return ErrUserNotFound
			}
			return err
		}
		if displayName != nil {
			name := strings.TrimSpace(*displayName)
			if len(name) > 80 {
				name = name[:80]
			}
			updated.DisplayName = name
		}
		if locale != nil {
			updated.Locale = normalizeLocale(*locale)
		}
		updated.UpdatedAt = now
		_, err := tx.ExecContext(ctx,
			`UPDATE users SET display_name = ?, locale = ?, updated_at = ? WHERE id = ?`,
			updated.DisplayName, updated.Locale, updated.UpdatedAt, userID,
		)
		return err
	})
	return updated, err
}

// DeleteAccount removes the user, cascades all SQLite rows, and deletes stored cover/audio files.
func (s *Service) DeleteAccount(ctx context.Context, userID string) error {
	var pathsToRemove []string
	err := s.store.WithWriteTx(ctx, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `SELECT file_path, thumb_path FROM covers WHERE user_id = ?`, userID)
		if err == nil {
			for rows.Next() {
				var p1, p2 string
				if rows.Scan(&p1, &p2) == nil {
					if p1 != "" {
						pathsToRemove = append(pathsToRemove, p1)
					}
					if p2 != "" {
						pathsToRemove = append(pathsToRemove, p2)
					}
				}
			}
			_ = rows.Close()
		}
		rows2, err := tx.QueryContext(ctx, `SELECT audio_path FROM ai_jobs WHERE user_id = ? AND audio_path IS NOT NULL`, userID)
		if err == nil {
			for rows2.Next() {
				var p string
				if rows2.Scan(&p) == nil && p != "" {
					pathsToRemove = append(pathsToRemove, p)
				}
			}
			_ = rows2.Close()
		}
		res, err := tx.ExecContext(ctx, `DELETE FROM users WHERE id = ?`, userID)
		if err != nil {
			return err
		}
		affected, _ := res.RowsAffected()
		if affected == 0 {
			return ErrUserNotFound
		}
		return nil
	})
	if err != nil {
		return err
	}
	for _, p := range pathsToRemove {
		_ = os.Remove(p)
	}
	return nil
}

func (s *Service) ParseAccessToken(raw string) (*Claims, error) {
	tok, err := jwt.ParseWithClaims(raw, &Claims{}, func(t *jwt.Token) (any, error) {
		if _, ok := t.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, fmt.Errorf("unexpected signing method")
		}
		return []byte(s.cfg.JWTSecret), nil
	})
	if err != nil || !tok.Valid {
		return nil, ErrInvalidToken
	}
	claims, ok := tok.Claims.(*Claims)
	if !ok || claims.UserID == "" {
		return nil, ErrInvalidToken
	}
	return claims, nil
}

func (s *Service) issueTokensTx(ctx context.Context, tx *sql.Tx, user User, familyID, deviceName string) (TokenPair, error) {
	now := time.Now().UTC()
	accessExp := now.Add(s.cfg.AccessTokenTTL)
	claims := Claims{
		UserID: user.ID,
		Email:  user.Email,
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   user.ID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(accessExp),
			Issuer:    "dreamspace",
		},
	}
	accessToken, err := jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString([]byte(s.cfg.JWTSecret))
	if err != nil {
		return TokenPair{}, err
	}

	rawBytes := make([]byte, 32)
	if _, err := rand.Read(rawBytes); err != nil {
		return TokenPair{}, err
	}
	rawRefresh := base64.RawURLEncoding.EncodeToString(rawBytes)
	refreshExp := now.Add(s.cfg.RefreshTokenTTL)
	if len(deviceName) > 80 {
		deviceName = deviceName[:80]
	}

	if _, err := tx.ExecContext(ctx,
		`INSERT INTO refresh_tokens(id, user_id, token_hash, family_id, device_name, expires_at, created_at)
		 VALUES (?, ?, ?, ?, ?, ?, ?)`,
		uuid.NewString(), user.ID, hashToken(rawRefresh), familyID, strings.TrimSpace(deviceName),
		refreshExp.Format(time.RFC3339), now.Format(time.RFC3339),
	); err != nil {
		return TokenPair{}, err
	}

	return TokenPair{
		AccessToken:  accessToken,
		RefreshToken: rawRefresh,
		ExpiresIn:    int64(s.cfg.AccessTokenTTL.Seconds()),
		User:         user,
	}, nil
}

func normalizeEmail(raw string) (string, error) {
	trimmed := strings.ToLower(strings.TrimSpace(raw))
	if trimmed == "" || len(trimmed) > 254 {
		return "", ErrInvalidEmail
	}
	addr, err := mail.ParseAddress(trimmed)
	if err != nil || strings.ToLower(addr.Address) != trimmed || !strings.Contains(trimmed, ".") {
		return "", ErrInvalidEmail
	}
	return trimmed, nil
}

func normalizeLocale(raw string) string {
	l := strings.ToLower(strings.TrimSpace(raw))
	if strings.HasPrefix(l, "en") {
		return "en"
	}
	return "ru"
}

func hashToken(raw string) string {
	sum := sha256.Sum256([]byte(raw))
	return hex.EncodeToString(sum[:])
}

func hashPassword(password string) (string, error) {
	salt := make([]byte, 16)
	if _, err := rand.Read(salt); err != nil {
		return "", err
	}
	const (
		memory      uint32 = 32 * 1024
		iterations  uint32 = 2
		parallelism uint8  = 2
		keyLen      uint32 = 32
	)
	key := argon2.IDKey([]byte(password), salt, iterations, memory, parallelism, keyLen)
	return fmt.Sprintf("$argon2id$v=19$m=%d,t=%d,p=%d$%s$%s",
		memory, iterations, parallelism,
		base64.RawStdEncoding.EncodeToString(salt),
		base64.RawStdEncoding.EncodeToString(key),
	), nil
}

func verifyPassword(password, encoded string) bool {
	parts := strings.Split(encoded, "$")
	if len(parts) != 6 || parts[1] != "argon2id" {
		return false
	}
	var memory, iterations uint32
	var parallelism uint8
	if _, err := fmt.Sscanf(parts[3], "m=%d,t=%d,p=%d", &memory, &iterations, &parallelism); err != nil {
		return false
	}
	salt, err := base64.RawStdEncoding.DecodeString(parts[4])
	if err != nil {
		return false
	}
	expected, err := base64.RawStdEncoding.DecodeString(parts[5])
	if err != nil {
		return false
	}
	derived := argon2.IDKey([]byte(password), salt, iterations, memory, parallelism, uint32(len(expected)))
	return subtle.ConstantTimeCompare(derived, expected) == 1
}
