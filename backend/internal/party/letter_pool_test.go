package party

import (
	"os"
	"strings"
	"testing"

	"wordchain/backend/internal/config"
	"wordchain/backend/internal/engine"
)

// The rule letters were chosen by how many words end and start with them
// (ROOMS_PLAN.md § 1.4). A dictionary edit that changes a count fails here:
// check the letter still works as a rule letter, then update the number.
func TestLetterPoolCounts(t *testing.T) {
	want := map[rune]struct{ ends, starts int }{
		'ق': {360, 467},
		'ش': {551, 790},
		'ک': {502, 889},
		'ف': {321, 600},
		'ع': {317, 515},
		'س': {460, 1533},
		'ب': {624, 2257},
	}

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

	if len(config.PartyRuleLetters) != len(want) {
		t.Fatalf("pool has %d letters, %d are pinned", len(config.PartyRuleLetters), len(want))
	}
	for _, letter := range config.PartyRuleLetters {
		w, ok := want[letter]
		if !ok {
			t.Errorf("%c: no pinned count", letter)
			continue
		}
		if ends[letter] != w.ends || starts[letter] != w.starts {
			t.Errorf("%c: ends %d / starts %d, pinned %d / %d",
				letter, ends[letter], starts[letter], w.ends, w.starts)
		}
	}
}
