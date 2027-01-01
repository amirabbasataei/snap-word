package service

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strings"
	"time"
)

const eitaaMessageURL = "https://eitaayar.ir/api/app/sendMessage"

// EitaaMessenger writes to a player in Eitaa, in the mini app's name:
// https://developer.eitaa.com/docs/Develop/SendMassage/. Eitaa delivers only to
// players who pressed the app's start button or opened its direct link, and each
// message costs one of the app's daily credits.
type EitaaMessenger struct {
	token      string
	url        string
	retryAfter []time.Duration // the waits before the second, third… try
	httpClient *http.Client
}

func NewEitaaMessenger(appToken string) *EitaaMessenger {
	return &EitaaMessenger{
		token:      appToken,
		url:        eitaaMessageURL,
		retryAfter: []time.Duration{5 * time.Second, time.Minute},
		httpClient: &http.Client{Timeout: 10 * time.Second},
	}
}

// EitaaRefusedError is an answer other than ok. Eitaa documents no codes; a bad
// token gives 400, with HTTP status 200.
type EitaaRefusedError struct {
	Code        int
	Description string
}

func (e *EitaaRefusedError) Error() string {
	return fmt.Sprintf("eitaa: refused (%d %s)", e.Code, e.Description)
}

// Send delivers text (Eitaa's Markdown) to the player with this Eitaa id.
func (m *EitaaMessenger) Send(ctx context.Context, eitaaID int64, text string) error {
	body, err := json.Marshal(map[string]any{"token": m.token, "chat_id": eitaaID, "text": text})
	if err != nil {
		return fmt.Errorf("eitaa message: %w", err)
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, m.url, bytes.NewReader(body))
	if err != nil {
		return fmt.Errorf("eitaa message: %w", err)
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := m.httpClient.Do(req)
	if err != nil {
		return fmt.Errorf("eitaa message: %w", err)
	}
	defer resp.Body.Close()

	var answer struct {
		OK          bool   `json:"ok"`
		ErrorCode   int    `json:"error_code"`
		Description string `json:"description"`
	}
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 1<<16))
	if err != nil {
		return fmt.Errorf("eitaa message: http %d: %w", resp.StatusCode, err)
	}
	if err := json.Unmarshal(raw, &answer); err != nil {
		return fmt.Errorf("eitaa message: http %d: %w", resp.StatusCode, err)
	}
	if !answer.OK {
		if answer.Description == "" { // seen in practice: keep what it did say, for the log
			said := strings.ReplaceAll(string(raw), m.token, "***")
			answer.Description = "answer: " + strings.ToValidUTF8(said[:min(len(said), 200)], "")
		}
		return &EitaaRefusedError{Code: answer.ErrorCode, Description: answer.Description}
	}
	return nil
}

// welcome greets a new player. Eitaa lists a mini app in the player's own
// mini-apps tab only after a message from it, so an unreachable server is tried
// again; a refusal (no permission, no credit, bad token) is not.
func (m *EitaaMessenger) welcome(ctx context.Context, eitaaID int64, userID string, coins int) {
	text := "سلام! به زنجیر خوش اومدی 🔗\n\nحرف آخر هر کلمه، حرف اول کلمهٔ بعدیه. ببین زنجیرت تا کجا می‌ره!"
	if coins > 0 {
		text += fmt.Sprintf("\n\n%s سکه هم هدیه گرفتی.", faNum(coins))
	}
	for try := 0; ; try++ {
		err := m.Send(ctx, eitaaID, text)
		if err == nil {
			slog.Info("eitaa welcome message sent", "userID", userID)
			return
		}
		var refused *EitaaRefusedError
		if errors.As(err, &refused) || try == len(m.retryAfter) {
			slog.Error("eitaa welcome message failed", "userID", userID, "tries", try+1, "error", err)
			return
		}
		time.Sleep(m.retryAfter[try])
	}
}

// WithEitaaMessages lets sign-up greet new Eitaa players. Without an app token,
// or outside prod, nobody is written to (as with OTP SMS).
func (s *AuthService) WithEitaaMessages() *AuthService {
	if s.cfg.Env == "prod" && s.cfg.EitaaAppToken != "" {
		s.eitaaMessages = NewEitaaMessenger(s.cfg.EitaaAppToken)
	}
	return s
}
