package broker

import (
	"time"
)

// Connection is one connection the egress proxy turned away, opened or closed, for the audit.
type Connection struct {
	Begin time.Time
	// Target is what the client asked for, as host:port.
	Target string
	// Address is the address dialled, once there is one.
	Address string
	// Outcome is "refused", "opened" or "closed".
	Outcome string
	// Reason says why a connection was refused.
	Reason string
	// Duration, Sent and Received describe a closed tunnel: how long it lasted and the bytes it
	// carried from the client and to it.
	Duration time.Duration
	Sent     int64
	Received int64
}

// connectionRecord is a connection's line, beside the commands' lines in the same day file.
type connectionRecord struct {
	Time       string `json:"time"`
	Kind       string `json:"kind"` // "connection"; a command's line has none
	Target     string `json:"target"`
	Address    string `json:"address,omitempty"`
	Outcome    string `json:"outcome"`
	Reason     string `json:"reason,omitempty"`
	DurationMS int64  `json:"duration_ms,omitempty"`
	Sent       int64  `json:"bytes_sent,omitempty"`
	Received   int64  `json:"bytes_received,omitempty"`
}

// Connection writes one line for c to the day file of c.Begin, with the same file rules as a
// command's line. An error wraps ErrAudit.
func (a *Audit) Connection(c Connection) error {
	af, err := a.open(c.Begin)
	if err != nil {
		return err
	}
	clean := cleaner(nil)
	return af.write(connectionRecord{
		Time:       c.Begin.UTC().Format(time.RFC3339Nano),
		Kind:       "connection",
		Target:     clean(c.Target),
		Address:    c.Address,
		Outcome:    c.Outcome,
		Reason:     c.Reason,
		DurationMS: c.Duration.Milliseconds(),
		Sent:       c.Sent,
		Received:   c.Received,
	})
}
