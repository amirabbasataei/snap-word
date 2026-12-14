package party

import (
	"log/slog"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

// The same socket limits as the 1v1 client (ws.Client).
const (
	writeWait      = 10 * time.Second
	pongWait       = 60 * time.Second
	pingPeriod     = (pongWait * 9) / 10
	maxMessageSize = 4096
	sendBuffer     = 256
)

// client is one WebSocket connection of a room's player. Closing is signalled
// on done, never by closing out, so a late send cannot panic.
type client struct {
	room   *Room
	userID string
	conn   *websocket.Conn
	out    chan []byte
	done   chan struct{}
	once   sync.Once
}

func newClient(room *Room, userID string, conn *websocket.Conn) *client {
	return &client{
		room:   room,
		userID: userID,
		conn:   conn,
		out:    make(chan []byte, sendBuffer),
		done:   make(chan struct{}),
	}
}

// send queues a message without blocking. A client that has fallen this far
// behind is dropped: it reconnects and receives a fresh snapshot.
func (c *client) send(msg []byte) {
	select {
	case <-c.done:
		return
	default:
	}
	select {
	case c.out <- msg:
	default:
		slog.Warn("party: send buffer full, dropping connection", "userID", c.userID)
		c.close()
	}
}

// close ends the connection once what is already queued has been written.
func (c *client) close() { c.once.Do(func() { close(c.done) }) }

// readPump pumps messages into the room until the connection ends.
func (c *client) readPump() {
	defer func() {
		c.room.disconnect(c)
		c.close()
		c.conn.Close()
	}()

	c.conn.SetReadLimit(maxMessageSize)
	_ = c.conn.SetReadDeadline(time.Now().Add(pongWait))
	c.conn.SetPongHandler(func(string) error {
		return c.conn.SetReadDeadline(time.Now().Add(pongWait))
	})

	for {
		_, msg, err := c.conn.ReadMessage()
		if err != nil {
			return
		}
		// Any traffic proves the peer is alive.
		_ = c.conn.SetReadDeadline(time.Now().Add(pongWait))
		c.room.handle(c, msg)
	}
}

func (c *client) write(kind int, msg []byte) error {
	_ = c.conn.SetWriteDeadline(time.Now().Add(writeWait))
	return c.conn.WriteMessage(kind, msg)
}

// writePump writes the queue to the connection and keeps it alive with pings.
func (c *client) writePump() {
	ticker := time.NewTicker(pingPeriod)
	defer func() {
		ticker.Stop()
		c.conn.Close() // unblocks readPump
	}()

	for {
		select {
		case msg := <-c.out:
			if err := c.write(websocket.TextMessage, msg); err != nil {
				return
			}
		case <-ticker.C:
			if err := c.write(websocket.PingMessage, nil); err != nil {
				return
			}
		case <-c.done:
			for {
				select {
				case msg := <-c.out:
					if err := c.write(websocket.TextMessage, msg); err != nil {
						return
					}
				default:
					_ = c.write(websocket.CloseMessage,
						websocket.FormatCloseMessage(websocket.CloseNormalClosure, ""))
					return
				}
			}
		}
	}
}
