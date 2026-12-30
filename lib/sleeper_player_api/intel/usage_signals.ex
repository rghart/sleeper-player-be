defmodule SleeperPlayerApi.Intel.UsageSignals do
  @moduledoc """
  Who has scored well under or over what his workload was worth lately
  (docs/dynasty-engine.md, M6).

  Expected points price a player's targets and carries at what an average
  player makes of them: a target in the end zone is worth more than one behind
  the line. Over a few games the gap between that and what he scored is mostly
  luck and matchup, so it tends to close:

    * **buy**: real volume, points well short of it.
    * **sell**: points well over his volume.

  Following Late Round's rule of thumb: about four games, and volume first, so
  a buy needs a workload worth starting. How often a flag was right in past
  seasons is `tested/0`, measured by priv/calibration/usage_backtest.py.

  **This is about points, not dynasty price.** In the same test, players
  flagged `buy` did not go on to gain market value (they lost more than
  others), so a caller must not present one as a value that will rise. Price
  is `Intel.DynastyScore`'s question.

  Pure. Weeks in (`WeeklyUsage.weeks/2`'s shape, in any order), one map per
  player out. Points are the league's own scoring of the stored stat lines.
  """

  alias SleeperPlayerApi.Intel.Projections

  @defaults [
    window: 4,
    min_games: 3,
    max_weeks_since: 2,
    gap: %{"QB" => 4.0, "RB" => 3.0, "WR" => 3.0, "TE" => 3.0},
    min_workload: %{"QB" => 14.0, "RB" => 9.0, "WR" => 9.0, "TE" => 9.0},
    role_change: 0.10,
    tested: nil
  ]

  @touchdowns ~w(pass_td rush_td rec_td)

  @doc "Every rule the flags are drawn under, from config over the defaults."
  def rules do
    Keyword.merge(@defaults, Application.get_env(:sleeper_player_api, __MODULE__, []))
    |> Map.new()
  end

  @doc "How the flags did on past seasons, from config. See the moduledoc."
  def tested, do: rules().tested

  @doc """
  One entry per player in `weeks`, unordered. `through` is the last week
  played by anyone, and `scoring` is Sleeper's `scoring_settings`.
  """
  @spec analyze([map], map, integer) :: [map]
  def analyze(weeks, scoring, through) do
    rules = rules()

    weeks
    |> Enum.sort_by(& &1.week)
    |> Enum.group_by(& &1.player_id)
    |> Enum.map(fn {player_id, own} -> player(player_id, own, scoring, through, rules) end)
  end

  defp player(player_id, own, scoring, through, rules) do
    games = Enum.map(own, &game(&1, scoring))
    recent = Enum.take(games, -rules.window)
    latest = List.last(own)

    window = summarize(recent)
    season = summarize(games)
    flag = flag(window, latest, through, rules)

    %{
      player_id: player_id,
      position: latest.position,
      team: latest.team,
      flag: flag,
      driver: flag && driver(window),
      recent: window,
      season: season,
      role: role(recent, games, rules),
      weeks: games
    }
  end

  defp game(week, scoring) do
    %{
      week: week.week,
      opponent: week.opponent,
      points: points(week.actual, scoring),
      expected: points(week.expected, scoring),
      touchdowns: touchdowns(week.actual),
      expected_touchdowns: touchdowns(week.expected),
      # What the touchdowns he scored beyond (or short of) his chances were
      # worth, which is not 6 each for a passer.
      touchdown_points:
        points(Map.take(week.actual, @touchdowns), scoring) -
          points(Map.take(week.expected, @touchdowns), scoring),
      target_share: week.target_share,
      carry_share: week.carry_share,
      snap_share: week.snap_share
    }
  end

  defp points(stats, scoring), do: Projections.projected_points(stats, scoring)
  defp touchdowns(stats), do: Enum.reduce(@touchdowns, 0, &(&2 + (stats[&1] || 0)))

  # Per-game averages. `gap` is points minus expected: positive is running hot.
  defp summarize(games) do
    points = mean(games, :points)
    expected = mean(games, :expected)

    %{
      games: length(games),
      points: points,
      expected: expected,
      gap: points - expected,
      touchdowns: sum(games, :touchdowns),
      expected_touchdowns: sum(games, :expected_touchdowns),
      touchdown_points: mean(games, :touchdown_points),
      target_share: mean(games, :target_share),
      carry_share: mean(games, :carry_share),
      snap_share: mean(games, :snap_share)
    }
  end

  # A player who has not appeared for weeks is hurt or benched, and four games
  # from October say nothing about what he is about to do.
  defp flag(window, latest, through, rules) do
    gap = rules.gap[latest.position]
    workload = rules.min_workload[latest.position]

    cond do
      gap == nil or window.games < rules.min_games -> nil
      through - latest.week > rules.max_weeks_since -> nil
      window.gap <= -gap and window.expected >= workload -> "buy"
      window.gap >= gap and window.points >= workload -> "sell"
      true -> nil
    end
  end

  # What most of the gap is made of. Touchdowns are the part a manager can
  # check at a glance ("5 on chances worth 2.1").
  defp driver(%{gap: gap, touchdown_points: touchdown_points}) do
    if touchdown_points / gap >= 0.5, do: "touchdowns", else: "yards_and_catches"
  end

  # His snaps in the window against the season before it: whether the job
  # itself is changing. Nil without enough games outside the window to compare.
  defp role(recent, games, rules) do
    before = Enum.drop(games, -length(recent))
    now = mean(recent, :snap_share)
    was = mean(before, :snap_share)

    cond do
      length(before) < rules.min_games or now == nil or was == nil -> nil
      now - was >= rules.role_change -> "growing"
      now - was <= -rules.role_change -> "shrinking"
      true -> "steady"
    end
  end

  defp sum(games, key), do: games |> Enum.map(& &1[key]) |> Enum.sum()

  # Nil only when no game has the figure at all; one without it (a missing
  # snap count) is left out of the average rather than counted as zero.
  defp mean(games, key) do
    case games |> Enum.map(& &1[key]) |> Enum.reject(&is_nil/1) do
      [] -> nil
      values -> Enum.sum(values) / length(values)
    end
  end
end
