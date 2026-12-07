package api

import (
	"context"
	"net/http"
	"strconv"
	"time"

	"github.com/coder/websocket"
)

func queryInt(r *http.Request, key string, def, min, max int64) int64 {
	v, err := strconv.ParseInt(r.URL.Query().Get(key), 10, 64)
	if err != nil {
		return def
	}
	if v < min {
		return min
	}
	if v > max {
		return max
	}
	return v
}

// handleFeed: GET /feed?after=<seq>&limit=100&wait=25 (wait>0 = long-poll).
func (s *Server) handleFeed(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	after := queryInt(r, "after", 0, 0, 1<<62)
	limit := int(queryInt(r, "limit", 100, 1, 500))
	wait := time.Duration(queryInt(r, "wait", 0, 0, int64(s.Cfg.MaxLongPoll/time.Second))) * time.Second

	// Subscribe before the first query so a commit between query and wait is not missed.
	var sub = s.Hub.Subscribe(p.SpaceID, p.DeviceID, false)
	defer s.Hub.Unsubscribe(sub)

	entries, err := s.Store.Feed(r.Context(), p, after, limit)
	if err != nil {
		s.internal(w, r, err)
		return
	}
	if len(entries) == 0 && wait > 0 {
		ctx, cancel := context.WithTimeout(r.Context(), wait)
		defer cancel()
	loop:
		for {
			select {
			case <-ctx.Done():
				break loop
			case <-sub.Closed:
				break loop
			case <-sub.C:
				entries, err = s.Store.Feed(r.Context(), p, after, limit)
				if err != nil {
					s.internal(w, r, err)
					return
				}
				if len(entries) > 0 {
					break loop
				}
			}
		}
		if r.Context().Err() != nil {
			return // client went away
		}
	}
	next := after
	items := make([]itemJSON, 0, len(entries))
	for _, e := range entries {
		j := toJSON(e.Item)
		acked := e.Acked
		if e.Item.SenderID != p.DeviceID {
			j.Acked = &acked
		}
		items = append(items, j)
		if e.Item.Seq != nil && *e.Item.Seq > next {
			next = *e.Item.Seq
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": items, "next_seq": next})
}

// handleEvents: GET /events, WebSocket "alarm clock". Token only in the
// Authorization header (never in the query string, it would end up in logs,
// and never a cookie). InsecureSkipVerify skips Origin: a browser page on
// another site cannot attach that header to a WebSocket handshake, so CSWSH
// does not apply.
func (s *Server) handleEvents(w http.ResponseWriter, r *http.Request) {
	p := principal(r)
	if s.Hub.CountWS(p.SpaceID, p.DeviceID) >= s.Cfg.MaxWSPerDevice {
		w.Header().Set("Retry-After", "30")
		writeErr(w, http.StatusTooManyRequests, "too_many_ws", "too many WebSocket connections for this device")
		return
	}
	sub := s.Hub.Subscribe(p.SpaceID, p.DeviceID, true)
	defer s.Hub.Unsubscribe(sub)
	c, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	defer c.CloseNow()
	ctx := c.CloseRead(r.Context())
	ping := time.NewTicker(s.Cfg.WSPing)
	defer ping.Stop()
	write := func(b []byte) error {
		wctx, cancel := context.WithTimeout(ctx, 15*time.Second)
		defer cancel()
		return c.Write(wctx, websocket.MessageText, b)
	}
	if write([]byte(`{"t":"hello","proto":1}`)) != nil {
		return
	}
	for {
		select {
		case <-ctx.Done():
			return
		case <-sub.Closed:
			c.Close(websocket.StatusCode(4403), "device revoked")
			return
		case b := <-sub.C:
			if write(b) != nil {
				return
			}
		case <-ping.C:
			if write([]byte(`{"t":"ping"}`)) != nil {
				return
			}
		}
	}
}
