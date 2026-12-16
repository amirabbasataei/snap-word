package party

import (
	"os"
	"strings"
	"testing"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// A rule letter needs enough words ending with it for the rule to fire, and
// enough starting with it for the next player to answer (ROOMS_PLAN.md § 1.4).
// A dictionary edit that drains a pool letter below either fails here.
func TestLetterPoolHasEnoughWords(t *testing.T) {
	const minEnds, minStarts = 300, 300

	data, err := os.ReadFile("../engine/data/fa.txt") // the file engine embeds
	if err != nil {
		t.Fatalf("read fa.txt: %v", err)
	}
	ends, starts := map[rune]int{}, map[rune]int{}
	seen := map[string]bool{}
	for _, line := range strings.Split(string(data), "\n") {
		w := strings.TrimSpace(line)
		if w == "" || seen[w] {
			continue
		}
		seen[w] = true
		if !engine.InBase(w) {
			t.Fatalf("%q is not in the embedded dictionary", w)
		}
		starts[engine.LetterAt(w, 1)]++
		ends[engine.LastLetter(w)]++
	}

	for _, letter := range config.PartyRuleLetters {
		if ends[letter] < minEnds || starts[letter] < minStarts {
			t.Errorf("%c: ends %d (need %d), starts %d (need %d)",
				letter, ends[letter], minEnds, starts[letter], minStarts)
		}
	}
}
