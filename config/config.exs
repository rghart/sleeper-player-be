# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :sleeper_player_api,
  ecto_repos: [SleeperPlayerApi.Repo],
  generators: [binary_id: true]

# Configures the endpoint
config :sleeper_player_api, SleeperPlayerApiWeb.Endpoint,
  url: [host: "localhost"],
  render_errors: [
    formats: [json: SleeperPlayerApiWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: SleeperPlayerApi.PubSub,
  live_view: [signing_salt: "D+bR61pb"],
  # Compress responses. Cowboy's own stream handler does it, because there
  # is no reverse proxy in front of this app — it is `plug_cowboy` talking
  # to the internet directly (`Plug.Static`'s `gzip: false` was never
  # relevant: that only ever served pre-compressed *static* files, and
  # every response here is dynamic JSON).
  #
  # It has to be `compress: true`, NOT
  # `protocol_options: [stream_handlers: [:cowboy_compress_h, ...]]`.
  # `:stream_handlers` is a top-level `Plug.Cowboy` option, not a Cowboy
  # protocol option, and `Plug.Cowboy.args/4` merges its own default
  # handlers *over* anything nested under `:protocol_options`. The nested
  # form compiles, boots, and silently does nothing — verified by curling
  # a 4 KB response and finding no `content-encoding` on it.
  #
  # Set on both listeners, not just https, because the http one is what
  # answers before `force_ssl` redirects — and set here rather than in
  # `prod.exs` so dev and prod compress alike. Phoenix deep-merges these
  # keyword lists, so the per-environment `port`/`ip` entries survive, as
  # does `SiteEncrypt.Phoenix.configure_https/1`'s cert merge.
  #
  # The measured effect on the endpoint that motivated this: 40,861 bytes
  # to 4,511 for `/availability` at pick 1 with ten targets.
  http: [compress: true],
  https: [compress: true]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :sleeper_player_api, SleeperPlayerApi.Mailer, adapter: Swoosh.Adapters.Local

# Configures Elixir's Logger
config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Sleeper API client rate limiter. Sleeper's documented ceiling is 1000
# calls/min; this is deliberately well under that — see the moduledoc on
# SleeperPlayerApi.RateLimiter for why.
config :sleeper_player_api, SleeperPlayerApi.RateLimiter, calls_per_minute: 300

# Leagues the leaguemate-intel crawler sweeps nightly (plan §3c). Not a
# secret — Sleeper league ids are public, and this one is already in the
# frontend's `src/urls.js`. One league today; making this per-user is the
# larger "configurable Sleeper user" change, not this one.
config :sleeper_player_api, :intel_leagues, [1_313_425_233_297_813_504]

# Season to crawl. Unset on purpose: the crawler falls back to the current
# calendar year, which is how Sleeper labels a season, so this rolls over
# without a deploy. Set it to pin a specific season.
# config :sleeper_player_api, :intel_season, "2026"

# The gap distribution of real accepted trades, every 5th percentile
# (0..100), from priv/calibration/real_trade_gaps.exs: 1,183 two-team trades
# in 138 dynasty leagues, Jan-Oct 2026, valued on KTC as of their own dates.
# Re-measure as the trade corpus grows.
config :sleeper_player_api, SleeperPlayerApi.Intel.TradeFairness,
  real_trade_quantiles: [
    0.0,
    0.0266,
    0.0528,
    0.072,
    0.0956,
    0.1218,
    0.1413,
    0.1654,
    0.1857,
    0.211,
    0.2348,
    0.2615,
    0.2896,
    0.3187,
    0.3489,
    0.3806,
    0.4138,
    0.4709,
    0.5203,
    0.584,
    0.9707
  ]

# Which KeepTradeCut value the engine reads: "crowd" (crowdsourced, what KTC
# shows by default), "trades" (values from real trades) or "blend" (KTC's mix
# of the two). Blend, because crowdsourcing alone overrates picks against
# what they fetch in real trades: a 2027 early 1st was 7,089 crowdsourced and
# 5,895 from trades on 2026-10-01. The app's Movers and rank list keep reading
# the crowdsourced list, which is also the only one with history.
config :sleeper_player_api, :ktc_basis, "blend"

# Power rankings (docs/dynasty-engine.md, M1). Tier lines are z-scores
# against the league average; `adp_ceiling` is the ADP depth that still
# counts. These are the values the frontend shipped with, and the parity
# fixtures in test/support/fixtures/power_rankings were captured under them:
# change one here and those tests will fail until the fixtures are
# recaptured against a frontend using the same number.
config :sleeper_player_api, SleeperPlayerApi.Intel.PowerRankings,
  thresholds: %{
    strong_now: 0.5,
    weak_now: -0.5,
    all_in_future: -0.5,
    rebuilding_future: 0,
    rebuilding_picks: 0
  },
  adp_ceiling: 300

# Dynasty signals (docs/dynasty-engine.md, M2). Starting values from the
# spec, to be tuned against real leagues the way the tier lines were.
#
# Weakness: how far from the league average, in z, a position group must be
# to count as a deficit or surplus.
config :sleeper_player_api, SleeperPlayerApi.Intel.Weakness, threshold: 0.5

# Aging: the age at which each position is past its cliff (a sell candidate
# on a team that is not contending), and the share of a contender's projected
# starting points past it that flags the team as aging. 25% measured
# 2026-10-01 on Ryan's five leagues: contenders' shares ran 6-37% (median
# 18%), and 25% flags 5 of 17. It was 40% against KTC value, which flagged
# nobody, because KTC already discounts age.
config :sleeper_player_api, SleeperPlayerApi.Intel.Aging,
  cutoffs: %{"QB" => 33, "RB" => 26, "WR" => 29, "TE" => 30},
  aging_share: 0.25

# Sells: the least KeepTradeCut value worth listing, and how weak a
# contender's group must be (z) to count as a buyer there. Measured
# 2026-10-01 on the same five leagues: 1,000 and z <= 0 listed 7 a team with
# "buyers" at a plain-average -0.0; 2,500 and -0.25 lists a median of 4 a
# team, about 1 of them with a real buyer.
config :sleeper_player_api, SleeperPlayerApi.Intel.SellSignals,
  min_value: 2500,
  buyer_max_z: -0.25

# Usage signals (docs/dynasty-engine.md, M6): points a game against what the
# workload was worth over the last `window` games. `gap` is how far apart they
# must be to flag, and `min_workload` how much volume a buy (or scoring a
# sell) needs first. A 0.10 change in snap share marks a role as changing.
#
# `tested` is what happened in each flagged player's next four games, seasons
# 2020-2026, PPR, running backs, receivers and tight ends. `peers` is what
# players with the same recent points but no gap scored, and `rate` how often
# the flag was right. Measured 2026-12-30 with
# priv/calibration/usage_backtest.py; re-measure if a rule above changes.
# Quarterbacks, tested apart: 74% of 232 buys rose and 83% of 173 sells fell.
config :sleeper_player_api, SleeperPlayerApi.Intel.UsageSignals,
  window: 4,
  min_games: 3,
  max_weeks_since: 2,
  gap: %{"QB" => 4.0, "RB" => 3.0, "WR" => 3.0, "TE" => 3.0},
  min_workload: %{"QB" => 14.0, "RB" => 9.0, "WR" => 9.0, "TE" => 9.0},
  role_change: 0.10,
  tested: %{
    seasons: "2020-2026",
    buy: %{flags: 966, before: 9.9, after: 11.6, peers: 9.7, rate: 0.61},
    sell: %{flags: 1588, before: 17.5, after: 13.2, peers: 14.6, rate: 0.82}
  }

# Matchups (docs/dynasty-engine.md, M6): how many average games a defense's
# rating is pulled towards zero by. Chosen 2026-12-30 so that the rating is
# about the size of the difference it makes: at 16, a defense rated +1 at QB or
# RB gave up 0.97 and 0.99 more in its next game; receivers and tight ends
# needed 24 (1.01 and 0.85). 2,656 games a position, 2020-2026,
# priv/calibration/matchup_backtest.py.
config :sleeper_player_api, SleeperPlayerApi.Intel.Matchups,
  shrink: %{"QB" => 16, "RB" => 16, "WR" => 24, "TE" => 24}

# Dynasty score (docs/dynasty-engine.md, M6): how far each stat moves a KTC
# value. `typical` is what players at the price have, as c0 + c1*p + c2*p^2
# with p = ln(value) - 8, and `effect` the change in log price per unit past
# it. `cap` is the most the sum may move a value, in logs (0.35 is -30%/+42%).
# A quarterback's age counts from 32, and nothing rates one up: see the module.
#
# Fitted 2026-12-30 by priv/calibration/dynasty_backtest.py on 7,931 player
# prices, 2020-2025, each with its price a year later. `tested` is the same
# fit on held-out seasons: the share of his value a player kept a year on
# (median), and how often it rose, by whether this rated him 10% up, 10% down
# or between.
config :sleeper_player_api, SleeperPlayerApi.Intel.DynastyScore,
  min_value: 1500,
  min_games: 5,
  cap: 0.35,
  down_only: ["QB"],
  fit: %{
    "QB" => [
      {"age", %{effect: -0.0630, typical: {33.396, 0.293, -1.624}, from: 32}}
    ],
    "RB" => [
      {"age", %{effect: -0.0396, typical: {25.821, -1.352, 0.139}}},
      {"workload", %{effect: 0.0154, typical: {9.078, 7.806, 1.672}}},
      {"efficiency", %{effect: 0.0693, typical: {-0.176, 0.441, 0.555}}},
      {"snap_trend", %{effect: 0.3469, typical: {0.001, 0.002, 0.013}}}
    ],
    "WR" => [
      {"age", %{effect: -0.0497, typical: {26.108, -0.873, -0.023}}},
      {"workload", %{effect: 0.0363, typical: {9.335, 6.516, 1.476}}},
      {"efficiency", %{effect: 0.0499, typical: {-0.152, 0.386, 0.934}}},
      {"snap_trend", %{effect: 0.5211, typical: {0.005, 0.003, -0.017}}}
    ],
    "TE" => [
      {"age", %{effect: -0.0420, typical: {26.824, -0.493, -0.054}}},
      {"workload", %{effect: 0.0338, typical: {8.244, 5.904, 1.685}}},
      {"efficiency", %{effect: 0.0703, typical: {0.063, 0.449, 0.309}}}
    ]
  },
  tested: %{
    prices: "expert dynasty ranks, 2020-2026",
    up: %{players: 1389, kept: 0.95, rose: 0.41},
    same: %{players: 5037, kept: 0.85, rose: 0.27},
    down: %{players: 1505, kept: 0.72, rose: 0.12}
  }

# Market draft corpus for ADP from real drafts (docs/dynasty-engine.md, M3).
# Sized 2026-10-01 against the VM: 949MB RAM (~330MB free), 13GB disk free.
# 1,500 calls is ~5 minutes at the 300/min limiter; at 150 complete drafts
# per format bucket the corpus tops out near 1,200 drafts, ~50MB.
config :sleeper_player_api, SleeperPlayerApi.Tasks.CrawlMarketDrafts,
  calls_per_run: 1_500,
  target_per_bucket: 150,
  revisit_days: 30

# Which drafts count: completed dynasty drafts with at least 8 teams from the
# last year; a startup is an all-players draft of 15+ rounds.
# ADP: the fewest drafts a player must go in to get one (an average over two
# picks is an anecdote), and the share of a "rookie" draft's picks that must
# be rookies for it to count (Sleeper's rookie flag also covers some veteran
# supplemental drafts). 0.75 measured 2026-10-01 on 269 production rookie
# drafts: 266 were 90%+ rookies, 1 was 80-90%, and the 2 veteran drafts were
# exactly 50% - which a 0.5 line let through.
config :sleeper_player_api, SleeperPlayerApi.Market.Adp,
  min_drafts: 5,
  rookie_min_share: 0.75

config :sleeper_player_api, SleeperPlayerApi.Market.Format,
  startup_min_rounds: 15,
  min_teams: 8,
  window_days: 365

# Trade ideas (docs/dynasty-engine.md, M4). Every idea is even on market
# value (KTC, package-adjusted) within `fair_band`. An uneven package is
# evened by the side ahead adding picks or bench players, as many as it takes,
# worth no more than `max_added_share` of the larger side. Candidates are
# players who don't start, or start in a group at z >= `surplus_z`, asked for
# where the asking team is at z <= `need_z`. Trades have no size limit: a beam
# search grows packages one player at a time, keeping the best `beam_width`
# each round, and stops after `max_evaluations_per_partner` - a bound on the
# work, not on the trade.
config :sleeper_player_api, SleeperPlayerApi.Intel.TradeSearch,
  # 20%, about the median gap of 1,183 real accepted trades (measured
  # 2026-10-01, see Intel.TradeFairness); 12% admitted only a quarter of them.
  fair_band: 0.20,
  max_added_share: 0.35,
  candidates_per_side: 8,
  surplus_z: 0.5,
  need_z: -0.25,
  beam_width: 12,
  max_evaluations_per_partner: 400,
  per_partner: 3,
  limit: 15

# Quantum cron jobs. Times are UTC; Central is UTC-5.
#
# Ordering matters: the player dump runs first because the intel crawler
# joins to `players` for name/position, and values land before the crawl so
# a fresh corpus is ranked against fresh market data. All three are well
# under a minute in practice (a warm crawl is ~22 API calls), but
# `overlap: false` means a pathological run can't stack on itself.
config :sleeper_player_api, SleeperPlayerApi.Scheduler,
  jobs: [
    # 3:00am Central — the nightly Sleeper player dump.
    {"0 8 * * *", {SleeperPlayerApi.Tasks.GetSleeperPlayerData, :get_sleeper_player_data, []}},

    # 3:30am Central — refresh market values from FantasyCalc.
    [
      name: :refresh_player_values,
      schedule: "30 8 * * *",
      task: {SleeperPlayerApi.Tasks.RefreshPlayerValues, :refresh_player_values, []},
      overlap: false
    ],

    # Hourly at :15 — refresh market values from KeepTradeCut.
    #
    # Hourly rather than nightly because KTC is continuously crowdsourced:
    # measured 2026-08-12, 7 of 500 values moved between two fetches roughly
    # two minutes apart. One 2.4MB request per run.
    #
    # At :15 so it never lands on the same minute as the nightly sweeps at
    # :00 and :30, which would have it contending with them four times a
    # night for nothing.
    #
    # `RefreshKtcValues` rather than the generic `RefreshPlayerValues`: KTC
    # ships players and rookie draft picks in one payload, bound for different
    # tables, and this way that costs one request instead of two. FantasyCalc
    # still runs through the generic task above, and stays the configured
    # `:player_value_source` — `Intel.Estimator` is calibrated against that
    # slice and this job must not re-base it.
    #
    # Note this writes a *daily close* to `player_value_history`, not 24 rows
    # a day: the hourly cadence is about catching a move promptly in the
    # current-value table, and the last write of a day wins in the series.
    [
      name: :refresh_ktc_values,
      schedule: "15 * * * *",
      task: {SleeperPlayerApi.Tasks.RefreshKtcValues, :refresh, []},
      overlap: false
    ],

    # 3:45am Central — Sleeper's season projections for the power rankings'
    # projection and ADP sources. One ~3MB request. Between the FantasyCalc
    # refresh at :30 and the draft sweep at 4:00 so it contends with neither.
    [
      name: :refresh_projections,
      schedule: "45 8 * * *",
      task: {SleeperPlayerApi.Tasks.RefreshProjections, :refresh, []},
      overlap: false
    ],

    # 4:00am Central — sweep leaguemate drafts. Completed drafts are
    # immutable and never refetched, so a warm run is cheap.
    [
      name: :crawl_leaguemate_drafts,
      schedule: "0 9 * * *",
      task: {SleeperPlayerApi.Tasks.CrawlLeaguemateDrafts, :crawl_configured_leagues, []},
      overlap: false
    ],

    # 4:30am Central — sweep leaguemate transactions. Last, because it is the
    # heaviest: measured against the live API at 365 calls cold and 189 warm,
    # against ~22 for a warm draft crawl. It runs after the draft sweep so the
    # two never contend for the same rate-limit bucket.
    #
    # A warm run stays at 189 rather than dropping further because the
    # offseason has no settled weeks: Sleeper files every offseason move under
    # week 1 and week 1 never closes, so the live week comes back every night.
    # That falls away once the season starts.
    [
      name: :crawl_leaguemate_transactions,
      schedule: "30 9 * * *",
      task: {SleeperPlayerApi.Tasks.CrawlLeaguemateTransactions, :crawl_configured_leagues, []},
      overlap: false
    ],

    # 5:15am Central — grow the market draft corpus (M3). Last and on its
    # own, after the transaction sweep has finished with the rate limiter,
    # because at up to 1,500 calls it is the longest job of the night.
    [
      name: :crawl_market_drafts,
      schedule: "15 10 * * *",
      task: {SleeperPlayerApi.Tasks.CrawlMarketDrafts, :run, []},
      overlap: false
    ],

    # 6:00am Central - the season's weekly usage from nflverse, which
    # rebuilds its files overnight after each game day. Two downloads, 6.5MB.
    # After the market crawl, so the two never hold memory at the same time.
    [
      name: :refresh_weekly_usage,
      schedule: "0 11 * * *",
      task: {SleeperPlayerApi.Tasks.RefreshWeeklyUsage, :refresh, []},
      overlap: false
    ]
  ]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
