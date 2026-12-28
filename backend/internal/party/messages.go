package party

// The room socket's JSON envelopes (ROOMS_PLAN.md § 2.1).

// Message types that are not rules events (those use EventType's values).
const (
	msgRoomState     = "room_state"
	msgGameStart     = "game_start"
	msgTimerUpdate   = "timer_update"
	msgRoomClosed    = "room_closed"
	msgTaunt         = "taunt"
	msgTauntRejected = "taunt_rejected"
	msgError         = "error"
	msgPong          = "pong"
)

// Why a room closed, or dropped one player.
const (
	closedWaitTimeout = "wait_timeout" // nobody started (or rematched) in time
	closedHostGone    = "host_gone"    // a waiting room with nobody left in a seat
	closedGameStarted = "game_started" // a rematch started without this player
	closedDisabled    = "rooms_disabled"
)

// Why a taunt or a message was turned down.
const (
	reasonRateLimited     = "rate_limited"
	reasonPremiumRequired = "premium_required"
)

// inMsg is a client → server message.
type inMsg struct {
	Type     string `json:"type"`
	Word     string `json:"word"`
	PlayerID string `json:"player_id"` // choose_next, remove_bot
	Level    string `json:"level"`     // add_bots
	Taunt    string `json:"taunt"`     // send_taunt
	Text     string `json:"text"`      // send_message
}

// outMsg is a server → client message. Which fields are set depends on Type.
type outMsg struct {
	Type  string     `json:"type"`
	State *roomState `json:"state,omitempty"` // room_state, game_start

	PlayerID   string `json:"player_id,omitempty"`
	Reason     string `json:"reason,omitempty"`
	Code       string `json:"code,omitempty"` // error
	Word       string `json:"word,omitempty"` // word_accepted only: rejected text is never relayed
	Letters    int    `json:"letters,omitempty"`
	Count      *int   `json:"count,omitempty"` // race; can be 0
	Penalty    int    `json:"penalty,omitempty"`
	Rule       Rule   `json:"rule,omitempty"`
	By         string `json:"by,omitempty"`
	Target     string `json:"target,omitempty"`
	Direction  string `json:"direction,omitempty"` // "cw" | "ccw"
	NextLetter string `json:"next_letter,omitempty"`
	MinLetters int    `json:"min_letters,omitempty"` // absent = no demand
	Round      int    `json:"round,omitempty"`

	DeadlineMs  int64 `json:"deadline_ms,omitempty"`  // turn, choose_window: the whole window
	RemainingMs int64 `json:"remaining_ms,omitempty"` // timer_update

	Places []placeState `json:"places,omitempty"` // game_over
	Chain  []chainState `json:"chain,omitempty"`  // game_over

	Taunt  string `json:"taunt,omitempty"`
	Text   string `json:"text,omitempty"`
	Custom bool   `json:"custom,omitempty"` // a subscriber wrote the text
}

// roomState is the full snapshot of a room.
type roomState struct {
	RoomID     string        `json:"room_id"`
	Code       string        `json:"code"`
	Status     Status        `json:"status"`
	Visibility Visibility    `json:"visibility"`
	HostID     string        `json:"host_id"`
	Settings   settingsState `json:"settings"`
	// Players are in join order while waiting and in turn order (clockwise)
	// once a game exists, the ones out included.
	Players   []seatState `json:"players"`
	Pot       int         `json:"pot"`
	StartInMs int64       `json:"start_in_ms,omitempty"` // the full-room countdown
	Game      *tableState `json:"game,omitempty"`        // while playing and on the result
}

type settingsState struct {
	Mode     Mode            `json:"mode"`
	Seats    int             `json:"seats"`
	Fee      int             `json:"fee"`
	TurnSec  int             `json:"turn_sec"`
	DropMs   int             `json:"drop_ms"`
	FloorSec int             `json:"floor_sec"`
	Target   int             `json:"target"`
	Rules    map[Rule]string `json:"rules"`
}

type seatState struct {
	PlayerID  string    `json:"player_id"`
	Username  string    `json:"username"`
	AvatarID  string    `json:"avatar_id,omitempty"`
	Premium   bool      `json:"premium,omitempty"`
	Seat      int       `json:"seat"`
	Connected bool      `json:"connected"`
	Count     *int      `json:"count,omitempty"` // race, during and after a game
	Out       OutReason `json:"out,omitempty"`
	Bot       string    `json:"bot,omitempty"` // a bot's level; absent for a person
}

// tableState is the running (or just finished) game.
type tableState struct {
	Direction     string       `json:"direction"`
	CurrentPlayer string       `json:"current_player,omitempty"` // empty once over
	Round         int          `json:"round"`
	TurnMs        int64        `json:"turn_ms"`     // length of the current window
	DeadlineMs    int64        `json:"deadline_ms"` // what is left of it
	NextLetter    string       `json:"next_letter,omitempty"`
	MinLetters    int          `json:"min_letters,omitempty"`
	Choosing      bool         `json:"choosing,omitempty"`
	Chain         []chainState `json:"chain"`
	Places        []placeState `json:"places,omitempty"` // once over
}

type chainState struct {
	PlayerID string `json:"player_id"`
	Word     string `json:"word"`
}

type placeState struct {
	PlayerID string `json:"player_id"`
	Place    int    `json:"place"` // 0 = out of the ranking
	Payout   int    `json:"payout"`
}

func direction(clockwise bool) string {
	if clockwise {
		return "cw"
	}
	return "ccw"
}

func chainStates(chain []ChainWord) []chainState {
	out := make([]chainState, len(chain))
	for i, w := range chain {
		out[i] = chainState{PlayerID: w.PlayerID, Word: w.Word}
	}
	return out
}

func placeStates(places []Standing) []placeState {
	out := make([]placeState, len(places))
	for i, p := range places {
		out[i] = placeState{PlayerID: p.PlayerID, Place: p.Place, Payout: p.Payout}
	}
	return out
}
