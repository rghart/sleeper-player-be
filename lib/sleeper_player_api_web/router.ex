defmodule SleeperPlayerApiWeb.Router do
  use SleeperPlayerApiWeb, :router

  pipeline :api do
    plug :accepts, ["json"]
    plug CORSPlug
  end

  scope "/", SleeperPlayerApiWeb do
    get "/", DefaultController, :index
  end

  scope "/api", SleeperPlayerApiWeb do
    pipe_through :api
    get "/", DefaultController, :index
  end

  scope "/api/v1", SleeperPlayerApiWeb do
    pipe_through :api
    get "/players", PlayerController, :index
    get "/players/active", PlayerController, :active
    get "/players/:id", PlayerController, :show
    get "/values", PlayerValueController, :index
    get "/dynasty-values", DynastyValueController, :index
    get "/faab", FaabController, :index
    get "/status", StatusController, :index
    get "/drafts/:draft_id/availability", AvailabilityController, :show
    get "/leagues/:league_id/intel", IntelController, :show
    get "/leagues/:league_id/trades", TradeController, :index
    get "/leagues/:league_id/trade-ideas", TradeIdeaController, :show
    get "/leagues/:league_id/rankings", LeagueRankingController, :show
    get "/leagues/:league_id/weaknesses", LeagueWeaknessController, :show
    get "/leagues/:league_id/sells", LeagueSellController, :show
    get "/leagues/:league_id/signals", LeagueSignalController, :show
    get "/leagues/:league_id/matchups", LeagueMatchupController, :show
    get "/leagues/:league_id/dynasty-scores", LeagueDynastyScoreController, :show
    get "/adp", AdpController, :index
    get "/adp/:bucket", AdpController, :show
    get "/users/:user_id/activity", ManagerActivityController, :show
    get "/users/:user/summary", UserSummaryController, :show
  end

  scope "/api/legacy", SleeperPlayerApiWeb do
    pipe_through :api
    get "/players", PlayerController, :legacy
  end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:sleeper_player_api, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through [:fetch_session, :protect_from_forgery]

      live_dashboard "/dashboard", metrics: SleeperPlayerApiWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end
end
