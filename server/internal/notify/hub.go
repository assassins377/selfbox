// Package notify is an in-process pub/sub "alarm clock" for WebSocket and
// long-poll clients. Events are hints only: clients always re-read /feed.
package notify

import (
	"encoding/json"
	"sync"
)

// Event is sent to clients as JSON, e.g. {"t":"new","seq":123}.
type Event struct {
	T        string `json:"t"`
	Seq      int64  `json:"seq,omitempty"`
	ItemID   string `json:"item_id,omitempty"`
	DeviceID string `json:"device_id,omitempty"`
	Action   string `json:"action,omitempty"`
}

// Sub is one subscriber (a WS connection or a long-poll waiter).
type Sub struct {
	C      chan []byte   // buffered; events are dropped if full
	Closed chan struct{} // closed when the hub kicks the subscriber (device revoked)
	space  string
	device string
	ws     bool
	once   sync.Once
}

// Hub fans events out per space.
type Hub struct {
	mu     sync.Mutex
	spaces map[string]map[*Sub]struct{}
}

// NewHub creates an empty hub.
func NewHub() *Hub { return &Hub{spaces: map[string]map[*Sub]struct{}{}} }

// Subscribe registers a subscriber for a space/device.
// ws marks WebSocket subscribers (counted against MAX_WS_PER_DEVICE).
func (h *Hub) Subscribe(space, device string, ws bool) *Sub {
	s := &Sub{C: make(chan []byte, 32), Closed: make(chan struct{}), space: space, device: device, ws: ws}
	h.mu.Lock()
	defer h.mu.Unlock()
	m := h.spaces[space]
	if m == nil {
		m = map[*Sub]struct{}{}
		h.spaces[space] = m
	}
	m[s] = struct{}{}
	return s
}

// Unsubscribe removes a subscriber.
func (h *Hub) Unsubscribe(s *Sub) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if m := h.spaces[s.space]; m != nil {
		delete(m, s)
		if len(m) == 0 {
			delete(h.spaces, s.space)
		}
	}
}

// CountWS returns how many WebSocket subscribers a device holds.
func (h *Hub) CountWS(space, device string) int {
	h.mu.Lock()
	defer h.mu.Unlock()
	n := 0
	for s := range h.spaces[space] {
		if s.device == device && s.ws {
			n++
		}
	}
	return n
}

// Publish sends ev to every subscriber in space (non-blocking).
func (h *Hub) Publish(space string, ev Event) {
	b, _ := json.Marshal(ev)
	h.mu.Lock()
	defer h.mu.Unlock()
	for s := range h.spaces[space] {
		select {
		case s.C <- b:
		default:
		}
	}
}

// Kick closes all subscriptions of a device (e.g. after revocation).
func (h *Hub) Kick(space, device string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	for s := range h.spaces[space] {
		if s.device == device {
			s.once.Do(func() { close(s.Closed) })
		}
	}
}
