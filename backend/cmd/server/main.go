package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/golang-migrate/migrate/v4"
	"github.com/golang-migrate/migrate/v4/database/postgres"
	"github.com/golang-migrate/migrate/v4/source/iofs"
	_ "github.com/lib/pq"
	"github.com/redis/go-redis/v9"

	"wordchain/backend/internal/adminui"
	"wordchain/backend/internal/config"
	"wordchain/backend/internal/handler"
	"wordchain/backend/internal/legal"
	"wordchain/backend/internal/middleware"
	"wordchain/backend/internal/party"
	"wordchain/backend/internal/repository"
	"wordchain/backend/internal/scheduler"
	"wordchain/backend/internal/service"
	"wordchain/backend/internal/ws"
	dbmigrations "wordchain/backend/migrations"
)

func main() {
	cfg := config.Load()
	setupLogger(cfg.Env, cfg.LogLevel)

	slog.Info("starting wordchain backend", "env", cfg.Env, "port", cfg.Port)

	db, err := connectDB(cfg.DatabaseURL)
	if err != nil {
		slog.Error("database connection failed", "error", err)
		os.Exit(1)
	}
	defer db.Close()

	if err := runMigrations(db); err != nil {
		slog.Error("migrations failed", "error", err)
		os.Exit(1)
	}

	rdb, err := connectRedis(cfg.RedisURL)
	if err != nil {
		slog.Error("redis connection failed", "error", err)
		os.Exit(1)
	}
	defer rdb.Close()

	if cfg.Env == "prod" {
		gin.SetMode(gin.ReleaseMode)
	}

	router := gin.New()
	router.Use(gin.Recovery())

	router.GET("/health", healthHandler(db, rdb))

	// Public Terms and Privacy pages (/terms, /privacy), embedded in the binary.
	legalSite, err := legal.New()
	if err != nil {
		slog.Error("render legal pages", "error", err)
		os.Exit(1)
	}
	handler.LegalRoutes(router, handler.NewLegalHandler(legalSite))

	// Dependency wiring
	userRepo := repository.NewUserRepository(db)
	matchRepo := repository.NewMatchRepository(db)
	statsRepo := repository.NewStatsRepository(db)
	powerupRepo := repository.NewPowerupRepository(db)
	friendRepo := repository.NewFriendshipRepository(db)
	lbRepo := repository.NewLeaderboardRepository(db)
	notifRepo := repository.NewNotificationRepository(db)

	notifSvc := service.NewNotificationService(cfg, notifRepo)
	streakSvc := service.NewStreakService(statsRepo, userRepo, notifSvc)
	ratingRepo := repository.NewRatingRepository(db)
	leaderboardSvc := service.NewLeaderboardService(rdb, userRepo, friendRepo, lbRepo, ratingRepo)
	ratingSvc := service.NewRatingService(ratingRepo, leaderboardSvc)

	kavenegarClient := service.NewKavenegarClient(cfg)
	if !kavenegarClient.Configured() {
		slog.Info("otp sms off: send-otp sends nothing, code 1111 is accepted", "env", cfg.Env)
	}
	authSvc := service.NewAuthService(userRepo, kavenegarClient, rdb, cfg).WithEitaaMessages()
	gameSvc := service.NewGameService(matchRepo, statsRepo, streakSvc, repository.NewDailyRepository(db))
	powerupSvc := service.NewPowerupService(powerupRepo, userRepo)
	monetizationSvc := service.NewMonetizationService(userRepo)
	purchaseSvc := service.NewPurchaseService(repository.NewPurchaseRepository(db), service.NewBazaarVerifier(cfg))
	catalogSvc := service.NewCatalogService(repository.NewCatalogRepository(db))
	perksSvc := service.NewPerksService(userRepo, catalogSvc)

	// Dictionary overlay (Phase 24): admin-approved words on top of fa.txt.
	wordRepo := repository.NewWordRepository(db)
	dictSvc := service.NewDictionaryService(wordRepo)
	if err := dictSvc.Load(context.Background()); err != nil {
		slog.Error("dictionary overrides load failed", "error", err)
		os.Exit(1)
	}
	wordMissSvc := service.NewWordMissService(rdb)

	messageSvc := service.NewMessageService(repository.NewPlayerMessageRepository(db))

	userHub := ws.NewUserHub()
	// The 1v1 rooms report who is playing through this, so that the group rooms
	// can tell who is in a match; every call is passed on to userHub.
	duelTracker := party.NewDuelTracker(userHub)
	hub := ws.NewHub(ws.RoomDeps{
		MatchRepo:      matchRepo,
		PowerupSvc:     powerupDeductor{powerupSvc},
		StreakSvc:      streakSvc,
		LeaderboardSvc: leaderboardSvc,
		XPSvc:          gameSvc,
		Coins:          userRepo,
		Perks:          userRepo,
		Usernames:      userRepo,
		Taunts:         catalogSvc,
		Messages:       messageSvc,
		WordMisses:     wordMissSvc,
		Rating:         ratingApplier{ratingSvc},
		Playing:        duelTracker,
	})

	matchSvc := service.NewMatchmakingService(rdb, hub, userRepo, ratingSvc)

	challengeRepo := repository.NewChallengeRepository(db)
	dailyRepo := repository.NewDailyRepository(db)
	friendSvc := service.NewFriendService(friendRepo, userRepo, notifSvc)
	challengeSvc := service.NewChallengeService(challengeRepo, userRepo, hub, notifSvc)
	userHub.SetFriendSource(func(ctx context.Context, userID string) ([]string, error) {
		friends, err := friendRepo.ListFriends(ctx, userID)
		if err != nil {
			return nil, err
		}
		ids := make([]string, 0, len(friends))
		for _, f := range friends {
			ids = append(ids, f.UserID)
		}
		return ids, nil
	})
	userRepo.SetRewardHook(func(userID string) {
		userHub.Notify(userID, "rewards_changed", nil)
	})
	friendSvc.SetNotifier(userHub)
	challengeSvc.SetNotifier(userHub)
	dailySvc, err := service.NewDailyService(dailyRepo, statsRepo, userRepo, cfg)
	if err != nil {
		slog.Error("daily service init failed", "error", err)
		os.Exit(1)
	}

	authHandler := handler.NewAuthHandler(authSvc, cfg)
	gameHandler := handler.NewGameHandler(gameSvc)
	powerupHandler := handler.NewPowerupHandler(powerupSvc)
	monetizationHandler := handler.NewMonetizationHandler(monetizationSvc)
	purchaseHandler := handler.NewPurchaseHandler(purchaseSvc)
	perksHandler := handler.NewPerksHandler(perksSvc)
	adminRepo := repository.NewAdminRepository(db)
	adminAuthSvc := service.NewAdminAuthService(adminRepo, rdb, cfg)
	auditSvc := service.NewAuditService(adminRepo)
	// Runtime switches (panel): while the OTP SMS switch is off, send-otp
	// delivers nothing and verify-otp accepts the fixed dev code 1111.
	settingsSvc := service.NewSettingsService(repository.NewSettingsRepository(db), auditSvc, kavenegarClient.Configured)
	authSvc.WithSettings(settingsSvc)
	adminSettingsHandler := handler.NewAdminSettingsHandler(settingsSvc)

	// Group rooms «اتاق» (Phase 31): their own hub, beside the 1v1 one.
	partyRepo := repository.NewPartyRepository(db)
	var partySvc *service.PartyService // set below, before any room exists
	partyHub := party.NewHub(party.Deps{
		Usernames:     userRepo,
		Perks:         partyPerks{userRepo},
		Taunts:        catalogSvc,
		Messages:      messageSvc,
		Streak:        streakSvc,
		WordMisses:    wordMissSvc,
		Playing:       userHub,
		Duel:          duelTracker,
		Ledger:        service.NewPartyLedger(partyRepo),
		Enabled:       func() bool { return settingsSvc.RoomsEnabled(context.Background()) },
		OnListChanged: func() { userHub.Broadcast("rooms_changed", nil) },
		Notify:        func(n party.Notice) { partySvc.Announce(n) },
		Store:         service.NewPartyRoomStore(rdb),
	})
	settingsSvc.OnRoomsSwitch(func(enabled bool) {
		if !enabled {
			partyHub.CloseIdle()
		}
	})
	partySvc = service.NewPartyService(service.PartyServiceDeps{
		Hub:      partyHub,
		Users:    userRepo,
		Friends:  friendRepo,
		Switch:   settingsSvc,
		Events:   userHub,
		Push:     notifSvc,
		Presence: userHub,
		Store:    partyRepo,
	})
	userHub.SetConnectHook(partySvc.DeliverInvites)
	// No game survived the last process: give back its fees. A failure is not
	// fatal, the next start tries again.
	if err := partySvc.RecoverAbandoned(context.Background()); err != nil {
		slog.Error("party recovery failed", "error", err)
	}
	// The rooms still waiting for players come back.
	if err := partyHub.Restore(context.Background()); err != nil {
		slog.Error("party rooms not restored", "error", err)
	}
	partyHandler := handler.NewPartyHandler(partySvc, authSvc)

	tournamentSvc := service.NewTournamentService(repository.NewTournamentRepository(db), userRepo, hub, notifSvc, auditSvc)
	tournamentSvc.SetNotifier(userHub)
	tournamentSvc.SetBroadcaster(userHub)
	authSvc.SetTournaments(tournamentSvc)
	tournamentHandler := handler.NewTournamentHandler(tournamentSvc, authSvc)
	appVersionHandler := handler.NewAppVersionHandler(service.NewAppVersionService(repository.NewAppReleaseRepository(db), auditSvc))
	catalogHandler := handler.NewCatalogHandler(catalogSvc, auditSvc)
	adminAuthHandler := handler.NewAdminAuthHandler(adminAuthSvc, auditSvc, cfg.AdminAPIKey)
	dashboardSvc := service.NewAdminDashboardService(adminRepo, hub, rdb, notifSvc)
	dashboardSvc.SetParty(partyHub)
	dashboardHandler := handler.NewAdminDashboardHandler(dashboardSvc)
	adminPartyHandler := handler.NewAdminPartyHandler(service.NewAdminPartyService(adminRepo, partyHub))
	adminMatchesHandler := handler.NewAdminMatchesHandler(service.NewAdminMatchService(adminRepo))
	adminMessagesHandler := handler.NewAdminMessagesHandler(service.NewAdminMessageService(adminRepo))
	adminUsersHandler := handler.NewAdminUsersHandler(service.NewAdminUserService(adminRepo, userRepo, authSvc, auditSvc))
	adminContentSvc, err := service.NewAdminContentService(adminRepo, dailyRepo, leaderboardSvc, userRepo, rdb, auditSvc, cfg)
	if err != nil {
		slog.Error("admin content service init failed", "error", err)
		os.Exit(1)
	}
	adminContentHandler := handler.NewAdminContentHandler(adminContentSvc)
	matchHandler := handler.NewMatchHandler(matchSvc)
	wsHandler := handler.NewWSHandler(hub, authSvc)
	userWSHandler := handler.NewUserWSHandler(userHub, authSvc)
	leaderboardHandler := handler.NewLeaderboardHandler(leaderboardSvc)
	friendHandler := handler.NewFriendHandler(friendSvc)
	friendHandler.SetPresence(userHub)
	challengeHandler := handler.NewChallengeHandler(challengeSvc)
	notificationHandler := handler.NewNotificationHandler(notifRepo)
	dailyHandler := handler.NewDailyHandler(dailySvc)

	analyticsRepo := repository.NewAnalyticsRepository(db)
	analyticsMaint := service.NewAnalyticsMaintenanceService(analyticsRepo, rdb)
	// The first partitions come from migration 014; make sure the current set
	// exists before serving in case the server was down across a month change.
	if err := analyticsMaint.EnsurePartitions(context.Background(), time.Now()); err != nil {
		slog.Error("analytics partitions failed", "error", err)
		os.Exit(1)
	}
	analyticsHandler := handler.NewAnalyticsHandler(service.NewAnalyticsService(analyticsRepo, rdb), authSvc)
	adminAnalyticsHandler := handler.NewAdminAnalyticsHandler(service.NewAdminAnalyticsService(adminRepo, rdb))
	wordHandler := handler.NewWordHandler(service.NewWordSuggestionService(wordRepo, rdb), dictSvc, authSvc)
	adminNotifSvc := service.NewAdminNotificationService(adminRepo, notifSvc, auditSvc)
	adminNotifSvc.SetBroadcaster(userHub)
	adminNotifHandler := handler.NewAdminNotificationsHandler(adminNotifSvc)
	inboxHandler := handler.NewInboxHandler(service.NewInboxService(repository.NewInboxRepository(db)))
	// A push still "sending" belongs to a process that stopped mid-delivery.
	if err := adminRepo.FailStaleCampaigns(context.Background()); err != nil {
		slog.Warn("could not close stale notification campaigns", "error", err)
	}
	adminWordsHandler := handler.NewAdminWordsHandler(service.NewAdminWordService(wordRepo, dictSvc, wordMissSvc, notifSvc, auditSvc))

	// Start background scheduler
	sched := scheduler.New(leaderboardSvc, statsRepo, notifSvc, challengeSvc, dailySvc, analyticsMaint, rdb)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go sched.Start(ctx)
	go tournamentSvc.Run(ctx)

	api := router.Group("/api/v1")

	// Auth routes (public)
	auth := api.Group("/auth")
	auth.POST("/send-otp", authHandler.SendOTP)
	auth.POST("/verify-otp", authHandler.VerifyOTP)
	auth.POST("/username-account", authHandler.CreateUsernameAccount)
	auth.POST("/eitaa", authHandler.SignInWithEitaa)
	auth.POST("/refresh", authHandler.Refresh)

	// Not behind RequireAuth: a WebSocket handshake cannot carry an
	// Authorization header, so ServeWS authenticates itself via the
	// `?token=` query param instead (see ws.go). Mounting it under
	// `protected` previously made every real WS connection fail — the
	// header-only middleware rejected the handshake before ServeWS's own
	// query-param check ever ran.
	api.GET("/ws/game/:roomID", wsHandler.ServeWS)
	api.GET("/ws/user", userWSHandler.Serve)

	// Premium perk catalogues: public reads (the avatar image is loaded by a
	// plain image request), operator-only writes.
	api.GET("/perks/catalog", catalogHandler.Get)
	api.GET("/avatars/:id/image", catalogHandler.AvatarImage)

	// Update check (public: guests are asked to update too).
	api.GET("/app/version", appVersionHandler.Check)
	// Tournament: the edition and the bracket are public (a guest sees them, a
	// Bearer token adds the caller's own place); everything that changes
	// something is under `protected` below.
	api.GET("/tournaments", tournamentHandler.Overview)
	api.GET("/tournaments/:id", tournamentHandler.Registration)
	api.GET("/tournaments/:id/bracket", tournamentHandler.Bracket)

	// Product analytics ingest: public so guests are tracked; a Bearer token
	// only fills user_id server-side.
	api.POST("/analytics/events", analyticsHandler.Ingest)

	// Word suggestions + dictionary delta (Phase 24). Both are public so guests
	// can report and keep their bundled word list current; a Bearer token only
	// attributes a report to the account.
	api.POST("/words/suggestions", wordHandler.Submit)
	api.GET("/dictionary/delta", wordHandler.Delta)

	// Admin API (Phase 23). Login is public but 404s until an admin exists or
	// a key is set; everything else needs a panel session or X-Admin-Key.
	adminAPI := api.Group("/admin", middleware.RequireAdminIP(cfg.AdminIPAllowlist))
	adminAPI.POST("/auth/login", middleware.RequireCSRFHeader(), adminAuthHandler.Login)
	admin := adminAPI.Group("", middleware.RequireAdmin(cfg.AdminAPIKey, adminAuthSvc))
	admin.POST("/auth/logout", adminAuthHandler.Logout)
	admin.GET("/auth/me", adminAuthHandler.Me)
	admin.GET("/dashboard/summary", dashboardHandler.Summary)
	admin.GET("/dashboard/timeseries", dashboardHandler.Timeseries)
	admin.GET("/users", adminUsersHandler.List)
	admin.GET("/users/:id", adminUsersHandler.Get)
	admin.GET("/matches", adminMatchesHandler.List)
	admin.GET("/matches/:id", adminMatchesHandler.Get)
	admin.GET("/messages", adminMessagesHandler.List)
	admin.GET("/party/live", adminPartyHandler.Live)
	admin.GET("/party/matches", adminPartyHandler.List)
	admin.GET("/party/matches/:id", adminPartyHandler.Get)
	admin.GET("/analytics/overview", adminAnalyticsHandler.Overview)
	admin.GET("/analytics/retention", adminAnalyticsHandler.Retention)
	admin.GET("/analytics/funnel", adminAnalyticsHandler.Funnel)
	admin.GET("/analytics/screens", adminAnalyticsHandler.Screens)
	admin.GET("/analytics/events", adminAnalyticsHandler.Events)
	admin.GET("/analytics/users/:id/timeline", adminAnalyticsHandler.UserTimeline)
	admin.GET("/analytics/installs/:id/timeline", adminAnalyticsHandler.InstallTimeline)
	admin.GET("/words/suggestions", adminWordsHandler.Queue)
	admin.GET("/words/suggestions/:id", adminWordsHandler.Detail)
	admin.GET("/dictionary/lookup", adminWordsHandler.Lookup)
	admin.GET("/dictionary/misses", adminWordsHandler.Misses)
	admin.GET("/dictionary/export", adminWordsHandler.Export)
	admin.GET("/notifications", adminNotifHandler.List)
	admin.GET("/notifications/reach", adminNotifHandler.Reach)
	admin.GET("/notifications/:id", adminNotifHandler.Get)
	admin.POST("/notifications/preview", adminNotifHandler.Preview)
	admin.GET("/settings/otp", adminSettingsHandler.OTP)
	admin.GET("/app-releases", appVersionHandler.AdminList)
	admin.GET("/tournaments", tournamentHandler.AdminList)
	admin.GET("/tournaments/:id", tournamentHandler.AdminGet)
	admin.GET("/taunts", adminContentHandler.Taunts)
	admin.GET("/avatars", adminContentHandler.Avatars)
	admin.GET("/avatars/:id/usage", adminContentHandler.AvatarUsage)
	admin.GET("/daily", adminContentHandler.DailyList)
	admin.GET("/daily/:date", adminContentHandler.DailyDetail)
	admin.GET("/leaderboards/weekly", adminContentHandler.WeeklyBoard)
	admin.GET("/leaderboards/alltime", adminContentHandler.AllTimeBoard)
	admin.GET("/leaderboards/rewards", adminContentHandler.WeeklyRewards)
	admin.PUT("/settings/otp", middleware.RequireRole(service.AdminRoleOwner), adminSettingsHandler.SetOTP)
	admin.GET("/settings/rooms", adminSettingsHandler.Rooms)
	admin.PUT("/settings/rooms", middleware.RequireRole(service.AdminRoleOwner), adminSettingsHandler.SetRooms)
	operator := admin.Group("", middleware.RequireRole(service.AdminRoleOperator))
	operator.POST("/words/suggestions/:id/approve", adminWordsHandler.Approve)
	operator.POST("/words/suggestions/:id/reject", adminWordsHandler.Reject)
	operator.POST("/notifications", adminNotifHandler.Send)
	operator.POST("/words/bulk", adminWordsHandler.Bulk)
	operator.POST("/dictionary/words", adminWordsHandler.SetWord)
	operator.POST("/dictionary/misses/dismiss", adminWordsHandler.DismissMiss)
	operator.PATCH("/daily/:date", adminContentHandler.SetStartLetter)
	operator.POST("/taunts/reorder", catalogHandler.ReorderTaunts)
	operator.POST("/users/:id/coins", adminUsersHandler.Coins)
	operator.POST("/users/:id/premium", adminUsersHandler.Premium)
	operator.PATCH("/users/:id/username", adminUsersHandler.Rename)
	operator.POST("/users/:id/avatar/clear", adminUsersHandler.ClearAvatar)
	operator.POST("/users/:id/ban", adminUsersHandler.Ban)
	operator.POST("/users/:id/unban", adminUsersHandler.Unban)
	operator.POST("/tournaments", tournamentHandler.AdminCreate)
	operator.PUT("/tournaments/:id", tournamentHandler.AdminUpdate)
	operator.POST("/tournaments/:id/cancel", tournamentHandler.AdminCancel)
	operator.POST("/tournaments/:id/players/:userId/remove", tournamentHandler.AdminRemovePlayer)
	operator.POST("/tournaments/:id/prizes/:userId/paid", tournamentHandler.AdminMarkPaid)
	operator.POST("/app-releases", appVersionHandler.AdminCreate)
	operator.PUT("/app-releases/:build", appVersionHandler.AdminUpdate)
	operator.DELETE("/app-releases/:build", appVersionHandler.AdminDelete)
	operator.PUT("/taunts/:id", catalogHandler.PutTaunt)
	operator.DELETE("/taunts/:id", catalogHandler.DeleteTaunt)
	operator.PUT("/avatars/:id", catalogHandler.PutAvatar)
	operator.DELETE("/avatars/:id", catalogHandler.DeleteAvatar)

	// Admin panel SPA (embedded build of admin/), served at /admin.
	adminUI := handler.NewAdminUIHandler(adminui.FS(), func(c *gin.Context) bool {
		return middleware.AdminEnabled(c.Request.Context(), cfg.AdminAPIKey, adminAuthSvc)
	})
	handler.AdminUIRoutes(router, adminUI, cfg.AdminIPAllowlist)

	// Protected routes
	protected := api.Group("/", middleware.RequireAuth(authSvc))
	protected.POST("/referral/redeem", authHandler.RedeemReferral)
	protected.GET("/referral/me", authHandler.GetMyReferral)
	protected.GET("/rewards", authHandler.GetRewards)
	protected.POST("/rewards/:id/claim", authHandler.ClaimReward)
	protected.POST("/game/solo", gameHandler.CreateSolo)
	protected.GET("/game/:id", gameHandler.GetGame)
	protected.GET("/words/suggestions/mine", wordHandler.Mine)
	protected.GET("/profile/stats", gameHandler.GetStats)
	protected.PATCH("/profile/username", authHandler.UpdateUsername)
	protected.GET("/profile/perks", perksHandler.Get)
	protected.GET("/profile/badges", tournamentHandler.Badges)
	protected.PATCH("/profile/avatar", perksHandler.SetAvatar)
	protected.GET("/powerup/inventory", powerupHandler.GetInventory)
	protected.POST("/powerup/use", powerupHandler.Use)
	protected.POST("/rewarded-ad/claim", monetizationHandler.RewardedAd)
	protected.POST("/payments/bazaar/verify", purchaseHandler.VerifyBazaar)
	protected.POST("/match/queue", matchHandler.JoinQueue)
	protected.DELETE("/match/queue", matchHandler.CancelQueue)
	protected.POST("/match/ai", matchHandler.StartAI)
	protected.GET("/leaderboard", leaderboardHandler.Get)

	// Friends
	protected.POST("/friends/request", friendHandler.SendRequest)
	protected.GET("/friends", friendHandler.ListFriends)
	protected.GET("/friends/requests", friendHandler.ListRequests)
	protected.POST("/friends/respond", friendHandler.RespondToRequest)
	protected.DELETE("/friends/:friendId", friendHandler.RemoveFriend)

	// Group rooms («اتاق»); the config, the public list and the socket are open.
	handler.PartyRoutes(api, protected, partyHandler)

	// Tournament («تورنمنت»)
	protected.POST("/tournaments/:id/register", tournamentHandler.Register)
	protected.DELETE("/tournaments/:id/register", tournamentHandler.Cancel)
	protected.POST("/tournaments/:id/waiting", tournamentHandler.JoinWaiting)
	protected.DELETE("/tournaments/:id/waiting", tournamentHandler.LeaveWaiting)
	protected.PUT("/tournaments/:id/reminder", tournamentHandler.Reminder)
	protected.POST("/tournaments/:id/match/join", tournamentHandler.JoinMatch)
	protected.POST("/tournaments/:id/prize/claim", tournamentHandler.ClaimPrize)

	// Friend challenges
	protected.POST("/challenges", challengeHandler.Create)
	protected.POST("/challenges/:id/respond", challengeHandler.Respond)
	protected.GET("/challenges/pending", challengeHandler.GetPending)
	protected.GET("/challenges/joinable", challengeHandler.GetJoinable)
	protected.GET("/challenges/:id", challengeHandler.Get)

	// Daily challenge
	protected.GET("/daily", dailyHandler.GetDaily)
	protected.POST("/daily/retry", dailyHandler.Retry)
	protected.GET("/daily/leaderboard", dailyHandler.GetLeaderboard)

	// Admin in-app messages
	protected.GET("/inbox", inboxHandler.List)
	protected.POST("/inbox/:id/read", inboxHandler.MarkRead)

	// Push notification token management
	protected.POST("/notifications/token", notificationHandler.RegisterToken)
	protected.DELETE("/notifications/token", notificationHandler.DeregisterToken)

	addr := fmt.Sprintf(":%s", cfg.Port)
	slog.Info("server listening", "addr", addr)
	if err := router.Run(addr); err != nil {
		slog.Error("server stopped", "error", err)
		os.Exit(1)
	}
}

func healthHandler(db *sql.DB, rdb *redis.Client) gin.HandlerFunc {
	return func(c *gin.Context) {
		ctx, cancel := context.WithTimeout(c.Request.Context(), 2*time.Second)
		defer cancel()

		if err := db.PingContext(ctx); err != nil {
			slog.Warn("health: db ping failed", "error", err)
			c.JSON(http.StatusServiceUnavailable, gin.H{"status": "db_unavailable"})
			return
		}
		if err := rdb.Ping(ctx).Err(); err != nil {
			slog.Warn("health: redis ping failed", "error", err)
			c.JSON(http.StatusServiceUnavailable, gin.H{"status": "redis_unavailable"})
			return
		}
		c.JSON(http.StatusOK, gin.H{"status": "ok"})
	}
}

func setupLogger(env, level string) {
	var l slog.Level
	switch level {
	case "debug":
		l = slog.LevelDebug
	case "warn":
		l = slog.LevelWarn
	case "error":
		l = slog.LevelError
	default:
		l = slog.LevelInfo
	}
	opts := &slog.HandlerOptions{Level: l}
	var handler slog.Handler
	if env == "prod" {
		handler = slog.NewJSONHandler(os.Stdout, opts)
	} else {
		handler = slog.NewTextHandler(os.Stdout, opts)
	}
	slog.SetDefault(slog.New(handler))
}

func connectDB(dsn string) (*sql.DB, error) {
	db, err := sql.Open("postgres", dsn)
	if err != nil {
		return nil, fmt.Errorf("sql.Open: %w", err)
	}
	db.SetMaxOpenConns(25)
	db.SetMaxIdleConns(5)
	db.SetConnMaxLifetime(5 * time.Minute)

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := db.PingContext(ctx); err != nil {
		db.Close()
		return nil, fmt.Errorf("db ping: %w", err)
	}
	slog.Info("database connected")
	return db, nil
}

func runMigrations(db *sql.DB) error {
	src, err := iofs.New(dbmigrations.FS, ".")
	if err != nil {
		return fmt.Errorf("iofs.New: %w", err)
	}
	driver, err := postgres.WithInstance(db, &postgres.Config{})
	if err != nil {
		return fmt.Errorf("migrate driver: %w", err)
	}
	m, err := migrate.NewWithInstance("iofs", src, "postgres", driver)
	if err != nil {
		return fmt.Errorf("migrate.NewWithInstance: %w", err)
	}
	if err := m.Up(); err != nil && !errors.Is(err, migrate.ErrNoChange) {
		return fmt.Errorf("migrate up: %w", err)
	}
	slog.Info("migrations applied")
	return nil
}

func connectRedis(rawURL string) (*redis.Client, error) {
	opts, err := redis.ParseURL(rawURL)
	if err != nil {
		return nil, fmt.Errorf("redis.ParseURL: %w", err)
	}
	rdb := redis.NewClient(opts)
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := rdb.Ping(ctx).Err(); err != nil {
		return nil, fmt.Errorf("redis ping: %w", err)
	}
	slog.Info("redis connected")
	return rdb, nil
}

// powerupDeductor adapts service.PowerupService to ws.PowerupDeductor (the ws
// package cannot import service without a cycle).
type powerupDeductor struct{ svc *service.PowerupService }

func (d powerupDeductor) UseItem(ctx context.Context, userID, powerupType string) (ws.PowerupReceipt, error) {
	use, err := d.svc.UseItem(ctx, userID, powerupType)
	if err != nil {
		return ws.PowerupReceipt{}, err
	}
	return ws.PowerupReceipt{Remaining: use.Remaining, Coins: use.Coins}, nil
}

// partyPerks adapts the user repository to party.PerkLookup (the party package
// does not import repository).
type partyPerks struct{ repo *repository.UserRepository }

func (p partyPerks) GetPerks(ctx context.Context, userIDs []string) (map[string]party.Perks, error) {
	perks, err := p.repo.GetPerks(ctx, userIDs)
	if err != nil {
		return nil, err
	}
	out := make(map[string]party.Perks, len(perks))
	for id, v := range perks {
		out[id] = party.Perks{Premium: v.Premium, AvatarID: v.AvatarID}
	}
	return out, nil
}

// ratingApplier adapts service.RatingService to ws.RatingApplier.
type ratingApplier struct{ svc *service.RatingService }

func (a ratingApplier) ApplyMatchResult(ctx context.Context, matchID, winnerID, loserID string) (*ws.RatingOutcome, error) {
	res, err := a.svc.ApplyMatchResult(ctx, matchID, winnerID, loserID)
	if err != nil || res == nil {
		return nil, err
	}
	out := &ws.RatingOutcome{Rated: res.Rated, Reason: res.Reason, Changes: make(map[string]ws.RatingChange, len(res.Changes))}
	for id, c := range res.Changes {
		out.Changes[id] = ws.RatingChange{Before: c.Before, After: c.After, Delta: c.Delta}
	}
	return out, nil
}

func (a ratingApplier) RatingsOf(ctx context.Context, userIDs []string) (map[string]int, error) {
	return a.svc.RatingsOf(ctx, userIDs)
}
