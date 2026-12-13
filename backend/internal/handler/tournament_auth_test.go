package handler

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

type fakeTokens struct{ valid string }

func (f fakeTokens) ParseAccessToken(t string) (string, string, error) {
	if t == f.valid {
		return "user-1", "name", nil
	}
	return "", "", errors.New("expired")
}

func TestTournamentOptionalUID(t *testing.T) {
	gin.SetMode(gin.TestMode)
	h := &TournamentHandler{auth: fakeTokens{valid: "good"}}
	cases := []struct {
		header string
		id     string
		ok     bool
		code   int
	}{
		{"", "", true, http.StatusOK},
		{"Bearer good", "user-1", true, http.StatusOK},
		{"Bearer expired", "", false, http.StatusUnauthorized},
		{"garbage", "", false, http.StatusUnauthorized},
	}
	for _, tc := range cases {
		w := httptest.NewRecorder()
		c, _ := gin.CreateTestContext(w)
		c.Request = httptest.NewRequest(http.MethodGet, "/tournament/bracket", nil)
		if tc.header != "" {
			c.Request.Header.Set("Authorization", tc.header)
		}
		id, ok := h.optionalUID(c)
		if id != tc.id || ok != tc.ok || (!ok && w.Code != tc.code) {
			t.Errorf("header %q: got (%q,%v,%d), want (%q,%v,%d)", tc.header, id, ok, w.Code, tc.id, tc.ok, tc.code)
		}
	}
}
