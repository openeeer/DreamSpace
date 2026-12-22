package main

import (
	"context"
	"errors"
	"log"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"dreamspace/backend/internal/ai"
	"dreamspace/backend/internal/auth"
	"dreamspace/backend/internal/config"
	"dreamspace/backend/internal/db"
	"dreamspace/backend/internal/dreams"
	"dreamspace/backend/internal/httpapi"
	"dreamspace/backend/internal/jobs"
)

func main() {
	cfg, err := config.Load(os.Getenv("ENV_FILE"))
	if err != nil {
		log.Fatalf("load config: %v", err)
	}

	store, err := db.Open(cfg.DBPath)
	if err != nil {
		log.Fatalf("open database: %v", err)
	}
	defer store.Close()

	authSvc := auth.NewService(store, cfg)
	dreamStore := dreams.NewStore(store)
	aiClient := ai.NewClient(cfg)
	jobMgr := jobs.NewManager(store, dreamStore, aiClient, cfg)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	jobMgr.Start(ctx)

	api := httpapi.NewServer(cfg, store, authSvc, dreamStore, jobMgr, aiClient)
	srv := &http.Server{
		Addr:              ":" + cfg.Port,
		Handler:           api.Router(),
		ReadHeaderTimeout: 10 * time.Second,
		ReadTimeout:       90 * time.Second,
		WriteTimeout:      0, // Required for long-lived SSE streams
		IdleTimeout:       120 * time.Second,
	}

	errCh := make(chan error, 1)
	go func() {
		log.Printf("DreamSpace backend listening on :%s (db=%s, ai_configured=%v)", cfg.Port, cfg.DBPath, aiClient.Configured())
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)

	select {
	case sig := <-sigCh:
		log.Printf("received %s, shutting down...", sig)
	case err := <-errCh:
		log.Fatalf("http server error: %v", err)
	}

	shutdownCtx, shutdownCancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer shutdownCancel()
	_ = srv.Shutdown(shutdownCtx)
	cancel()
	jobMgr.Stop()
	log.Printf("DreamSpace backend stopped cleanly")
}
