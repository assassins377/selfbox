// Package config loads relayd settings from environment variables (see PLAN §7).
package config

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

// Config holds all relay settings. Zero values are never used directly:
// call Default() or FromEnv().
type Config struct {
	Listen          string
	DataDir         string
	PathPrefix      string
	TrustProxy      bool
	MaxChunkBytes   int64
	MaxItemBytes    int64
	SpaceQuotaBytes int64
	MaxMetaBytes    int64
	MaxInlineBytes  int64
	DefaultTTL      time.Duration
	MaxTTL          time.Duration
	AckGrace        time.Duration
	UploadStale     time.Duration
	TokenTTL        time.Duration
	ChallengeTTL    time.Duration
	InviteTTL       time.Duration
	BootstrapTTL    time.Duration
	RateAuthPerMin  int
	PairTTL         time.Duration
	PairMaxPending  int
	RatePairCreate  int
	RatePairPoll    int
	MaxWSPerDevice  int
	WSPing          time.Duration
	MaxLongPoll     time.Duration
	JanitorInterval time.Duration
	ExposeVersion   bool
	LogLevel        string
}

// Default returns the protocol defaults from PLAN §5.1 / §7.
func Default() Config {
	return Config{
		Listen:          "0.0.0.0:8080",
		DataDir:         "/data",
		PathPrefix:      "/mbx/v1",
		TrustProxy:      false,
		MaxChunkBytes:   8 << 20,
		MaxItemBytes:    4 << 30,
		SpaceQuotaBytes: 10 << 30,
		MaxMetaBytes:    64 << 10,
		MaxInlineBytes:  4 << 10,
		DefaultTTL:      7 * 24 * time.Hour,
		MaxTTL:          30 * 24 * time.Hour,
		AckGrace:        time.Hour,
		UploadStale:     24 * time.Hour,
		TokenTTL:        24 * time.Hour,
		ChallengeTTL:    60 * time.Second,
		InviteTTL:       10 * time.Minute,
		BootstrapTTL:    time.Hour,
		RateAuthPerMin:  20,
		PairTTL:         10 * time.Minute,
		PairMaxPending:  200,
		RatePairCreate:  10,
		RatePairPoll:    120,
		MaxWSPerDevice:  3,
		WSPing:          30 * time.Second,
		MaxLongPoll:     60 * time.Second,
		JanitorInterval: 10 * time.Minute,
		ExposeVersion:   true,
		LogLevel:        "info",
	}
}

// FromEnv overlays environment variables on top of Default().
func FromEnv() (Config, error) {
	c := Default()
	var errs []string
	str := func(key string, dst *string) {
		if v, ok := os.LookupEnv(key); ok && v != "" {
			*dst = v
		}
	}
	i64 := func(key string, dst *int64) {
		if v, ok := os.LookupEnv(key); ok && v != "" {
			n, err := strconv.ParseInt(v, 10, 64)
			if err != nil || n <= 0 {
				errs = append(errs, key)
				return
			}
			*dst = n
		}
	}
	integer := func(key string, dst *int) {
		var n int64 = int64(*dst)
		i64(key, &n)
		*dst = int(n)
	}
	secs := func(key string, dst *time.Duration) {
		var n int64 = int64(*dst / time.Second)
		i64(key, &n)
		*dst = time.Duration(n) * time.Second
	}
	boolean := func(key string, dst *bool) {
		if v, ok := os.LookupEnv(key); ok && v != "" {
			b, err := strconv.ParseBool(v)
			if err != nil {
				errs = append(errs, key)
				return
			}
			*dst = b
		}
	}
	str("RELAY_LISTEN", &c.Listen)
	str("RELAY_DATA_DIR", &c.DataDir)
	str("RELAY_PATH_PREFIX", &c.PathPrefix)
	boolean("RELAY_TRUST_PROXY", &c.TrustProxy)
	i64("MAX_CHUNK_BYTES", &c.MaxChunkBytes)
	i64("MAX_ITEM_BYTES", &c.MaxItemBytes)
	i64("SPACE_QUOTA_BYTES", &c.SpaceQuotaBytes)
	secs("DEFAULT_TTL_S", &c.DefaultTTL)
	secs("MAX_TTL_S", &c.MaxTTL)
	secs("ACK_GRACE_S", &c.AckGrace)
	secs("JANITOR_INTERVAL_S", &c.JanitorInterval)
	integer("RATE_AUTH_PER_IP_PER_MIN", &c.RateAuthPerMin)
	secs("PAIR_TTL_S", &c.PairTTL)
	integer("PAIR_MAX_PENDING", &c.PairMaxPending)
	integer("RATE_PAIR_CREATE_PER_IP_PER_MIN", &c.RatePairCreate)
	integer("RATE_PAIR_POLL_PER_IP_PER_MIN", &c.RatePairPoll)
	integer("MAX_WS_PER_DEVICE", &c.MaxWSPerDevice)
	boolean("RELAY_EXPOSE_VERSION", &c.ExposeVersion)
	str("LOG_LEVEL", &c.LogLevel)
	if len(errs) > 0 {
		return c, fmt.Errorf("invalid env values: %s", strings.Join(errs, ", "))
	}
	c.PathPrefix = "/" + strings.Trim(c.PathPrefix, "/")
	if c.DefaultTTL > c.MaxTTL {
		c.DefaultTTL = c.MaxTTL
	}
	return c, nil
}
