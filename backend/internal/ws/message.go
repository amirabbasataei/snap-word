package ws

import "wordchain/backend/internal/chat"

var (
	// ErrEmptyMessage: nothing left of a free-text message after cleaning.
	ErrEmptyMessage = chat.ErrEmptyMessage
	// ErrMessageTooLong: more than config.CustomMessageMaxRunes letters.
	ErrMessageTooLong = chat.ErrMessageTooLong
)

// CleanCustomMessage normalises a subscriber's free text (see chat.Clean).
func CleanCustomMessage(raw string) (string, error) { return chat.Clean(raw) }
