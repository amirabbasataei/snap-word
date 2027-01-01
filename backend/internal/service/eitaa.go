package service

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/repository"
)

var (
	ErrEitaaUnavailable = errors.New("eitaa_unavailable")  // no app token on this server
	ErrInvalidEitaaData = errors.New("invalid_eitaa_data") // unsigned, forged or malformed init data
	ErrEitaaDataExpired = errors.New("eitaa_data_expired") // genuine, but opened too long ago
)

// EitaaUser is the player Eitaa vouches for.
type EitaaUser struct {
	ID int64
}

// VerifyEitaaInitData checks the init data Eitaa hands the mini app and returns
// whose it is. Eitaa signs the fields, sorted and joined as "key=value" lines,
// with HMAC-SHA256 under a key derived from the app token, which only Eitaa and
// this server know: https://developer.eitaa.com/docs/Develop/AuthorizationViaHash.
func VerifyEitaaInitData(initData, appToken string, now time.Time) (EitaaUser, error) {
	if appToken == "" {
		return EitaaUser{}, ErrEitaaUnavailable
	}
	values, err := url.ParseQuery(initData)
	if err != nil {
		return EitaaUser{}, ErrInvalidEitaaData
	}
	got, err := hex.DecodeString(values.Get("hash"))
	if err != nil {
		return EitaaUser{}, ErrInvalidEitaaData
	}

	lines := make([]string, 0, len(values))
	for key, v := range values {
		if len(v) != 1 {
			return EitaaUser{}, ErrInvalidEitaaData // a repeated field has no one meaning
		}
		if key != "hash" {
			lines = append(lines, key+"="+v[0])
		}
	}
	sort.Strings(lines)
	secret := hmacSHA256([]byte("WebAppData"), appToken)
	if !hmac.Equal(got, hmacSHA256(secret, strings.Join(lines, "\n"))) {
		return EitaaUser{}, ErrInvalidEitaaData
	}

	authDate, err := strconv.ParseInt(values.Get("auth_date"), 10, 64)
	if err != nil {
		return EitaaUser{}, ErrInvalidEitaaData
	}
	if now.Sub(time.Unix(authDate, 0)) > config.EitaaInitDataMaxAge {
		return EitaaUser{}, ErrEitaaDataExpired
	}

	var user struct {
		ID int64 `json:"id"`
	}
	if err := json.Unmarshal([]byte(values.Get("user")), &user); err != nil || user.ID <= 0 {
		return EitaaUser{}, ErrInvalidEitaaData
	}
	return EitaaUser{ID: user.ID}, nil
}

func hmacSHA256(key []byte, message string) []byte {
	mac := hmac.New(sha256.New, key)
	mac.Write([]byte(message))
	return mac.Sum(nil)
}

// SignInWithEitaa signs a player in with Eitaa's init data and creates their
// account the first time. There is nothing to type: Eitaa forbids mini apps from
// asking for a phone number or a login of their own. The new account gets a
// generated username (renamed on the profile page) and the welcome coins. It does
// not get the «register your phone» message: the Eitaa account is the way back in.
func (s *AuthService) SignInWithEitaa(ctx context.Context, initData string) (*TokenPair, VerifyResult, error) {
	eitaaUser, err := VerifyEitaaInitData(initData, s.cfg.EitaaAppToken, s.now())
	if err != nil {
		return nil, VerifyResult{}, err
	}

	user, err := s.userRepo.GetUserByEitaaID(ctx, eitaaUser.ID)
	isNew := errors.Is(err, repository.ErrUserNotFound)
	if isNew {
		user, err = s.createEitaaAccount(ctx, eitaaUser.ID)
		if errors.Is(err, repository.ErrEitaaIDExists) {
			// The app was opened twice at once and the other request was first.
			isNew = false
			user, err = s.userRepo.GetUserByEitaaID(ctx, eitaaUser.ID)
		}
	}
	if err != nil {
		return nil, VerifyResult{}, fmt.Errorf("SignInWithEitaa: %w", err)
	}
	if user.BannedAt != nil {
		return nil, VerifyResult{}, ErrAccountBanned
	}

	result := VerifyResult{UserID: user.ID, Username: user.Username, IsNewUser: isNew}
	if isNew {
		// The account exists and works without these: a failure is logged, not fatal.
		for _, campaignID := range s.signupPromos(ctx) {
			if campaignID == config.TournamentPromoCampaignID {
				continue // entering one takes a verified phone number
			}
			if err := s.userRepo.AddInboxMessage(ctx, user.ID, campaignID); err != nil {
				slog.Error("signup message failed", "userID", user.ID, "campaign", campaignID, "error", err)
			}
		}
		if err := s.userRepo.AwardCoins(ctx, user.ID, config.CoinWelcome); err != nil {
			slog.Error("eitaa account welcome coins failed", "userID", user.ID, "error", err)
		} else {
			user.Coins += config.CoinWelcome
			result.GiftCoins = config.CoinWelcome
		}
		slog.Info("eitaa account created", "userID", user.ID)
		if s.eitaaMessages != nil {
			go s.eitaaMessages.welcome(context.WithoutCancel(ctx), eitaaUser.ID, user.ID, result.GiftCoins)
		}
	}
	result.Coins = user.Coins

	pair, err := s.generateTokenPair(user.ID, user.Username)
	if err != nil {
		return nil, VerifyResult{}, err
	}
	pair.HasPhone = user.HasPhone()
	return pair, result, nil
}

func (s *AuthService) createEitaaAccount(ctx context.Context, eitaaID int64) (*repository.User, error) {
	const maxAttempts = 5
	for range maxAttempts {
		username, err := generateUsername()
		if err != nil {
			return nil, err
		}
		code, err := generateReferralCode()
		if err != nil {
			return nil, err
		}
		user, err := s.userRepo.CreateEitaaAccount(ctx, eitaaID, username, code)
		if errors.Is(err, repository.ErrUsernameExists) || errors.Is(err, repository.ErrReferralCodeExists) {
			continue
		}
		return user, err
	}
	return nil, fmt.Errorf("createEitaaAccount: exhausted %d attempts", maxAttempts)
}
