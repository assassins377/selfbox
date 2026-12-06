// Command relayd is the selfbox MBX v1 store-and-forward relay.
//
//	relayd serve                 run the HTTP server
//	relayd bootstrap-token       print a one-time token for POST /spaces (TTL 1h)
//	relayd list-devices          list registered devices
//	relayd purge [--dry-run]     run the janitor once
//	relayd stats                 print counters
//	relayd version
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/rs/zerolog"

	"github.com/assassins377/selfbox/server/internal/api"
	"github.com/assassins377/selfbox/server/internal/blob"
	"github.com/assassins377/selfbox/server/internal/config"
	"github.com/assassins377/selfbox/server/internal/janitor"
	"github.com/assassins377/selfbox/server/internal/notify"
	"github.com/assassins377/selfbox/server/internal/store"
)

func usage() {
	fmt.Fprintln(os.Stderr, `usage: relayd <serve|bootstrap-token|list-devices|purge [--dry-run]|stats|version>
configuration via env: RELAY_LISTEN, RELAY_DATA_DIR, RELAY_PATH_PREFIX, RELAY_TRUST_PROXY,
MAX_CHUNK_BYTES, MAX_ITEM_BYTES, SPACE_QUOTA_BYTES, DEFAULT_TTL_S, MAX_TTL_S, ACK_GRACE_S,
RATE_AUTH_PER_IP_PER_MIN, MAX_WS_PER_DEVICE, JANITOR_INTERVAL_S, RELAY_EXPOSE_VERSION, LOG_LEVEL`)
}

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	cfg, err := config.FromEnv()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(2)
	}
	lvl, err := zerolog.ParseLevel(cfg.LogLevel)
	if err != nil {
		lvl = zerolog.InfoLevel
	}
	log := zerolog.New(os.Stderr).Level(lvl).With().Timestamp().Logger()
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	cmd, args := os.Args[1], os.Args[2:]
	if cmd == "version" {
		fmt.Printf("relayd %s (proto %d)\n", api.ServerVersion, api.ProtoVersion)
		return
	}
	if cmd == "help" || cmd == "-h" || cmd == "--help" {
		usage()
		return
	}
	st, err := store.Open(ctx, cfg.DataDir)
	if err != nil {
		log.Fatal().Err(err).Msg("open store")
	}
	defer st.Close()
	bl, err := blob.New(cfg.DataDir)
	if err != nil {
		log.Fatal().Err(err).Msg("open blobs")
	}
	jan := &janitor.Janitor{Store: st, Blobs: bl, UploadStale: cfg.UploadStale, AckGrace: cfg.AckGrace, Log: log}

	switch cmd {
	case "serve":
		serve(ctx, cfg, st, bl, jan, log)
	case "bootstrap-token":
		tok, err := st.CreateBootstrap(ctx, cfg.BootstrapTTL)
		if err != nil {
			log.Fatal().Err(err).Msg("bootstrap-token")
		}
		fmt.Println(tok)
		fmt.Fprintf(os.Stderr, "one-time bootstrap token, valid %s; use it in POST %s/spaces\n", cfg.BootstrapTTL, cfg.PathPrefix)
	case "list-devices":
		devs, err := st.ListDevices(ctx, "")
		if err != nil {
			log.Fatal().Err(err).Msg("list-devices")
		}
		fmt.Printf("%-32s  %-32s  %-20s  %-20s  %s\n", "DEVICE", "SPACE", "CREATED", "LAST_SEEN", "STATUS")
		for _, d := range devs {
			status := "active"
			if d.RevokedAt != nil {
				status = "revoked"
			}
			fmt.Printf("%-32s  %-32s  %-20s  %-20s  %s\n", d.ID, d.SpaceID,
				time.Unix(d.CreatedAt, 0).UTC().Format(time.DateTime), time.Unix(d.LastSeen, 0).UTC().Format(time.DateTime), status)
		}
	case "purge":
		fs := flag.NewFlagSet("purge", flag.ExitOnError)
		dry := fs.Bool("dry-run", false, "only report what would be removed")
		_ = fs.Parse(args)
		rep, err := jan.RunOnce(ctx, *dry)
		if err != nil {
			log.Fatal().Err(err).Msg("purge")
		}
		out, _ := json.MarshalIndent(map[string]any{"dry_run": *dry, "report": rep}, "", "  ")
		fmt.Println(string(out))
	case "stats":
		s, err := st.GetStats(ctx)
		if err != nil {
			log.Fatal().Err(err).Msg("stats")
		}
		out, _ := json.MarshalIndent(s, "", "  ")
		fmt.Println(string(out))
	default:
		usage()
		os.Exit(2)
	}
}

func serve(ctx context.Context, cfg config.Config, st *store.Store, bl *blob.Store, jan *janitor.Janitor, log zerolog.Logger) {
	srv := api.New(cfg, st, bl, notify.NewHub(), log)
	hs := &http.Server{
		Addr:              cfg.Listen,
		Handler:           srv.Handler(),
		ReadHeaderTimeout: 15 * time.Second,
		IdleTimeout:       120 * time.Second,
		// No global Read/WriteTimeout: chunk bodies on slow links and long-poll/WS are long-lived.
	}
	go jan.Loop(ctx, cfg.JanitorInterval)
	go func() {
		<-ctx.Done()
		sctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = hs.Shutdown(sctx)
	}()
	log.Info().Str("listen", cfg.Listen).Str("prefix", cfg.PathPrefix).Str("data", cfg.DataDir).Str("version", api.ServerVersion).Msg("relayd serving")
	if err := hs.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		log.Fatal().Err(err).Msg("listen")
	}
	log.Info().Msg("relayd stopped")
}
