defmodule SleeperPlayerApi.Intel.Matchups do
  @moduledoc """
  How many points each defense gives up to each position, adjusted for who it
  has played (docs/dynasty-engine.md, M6).

  Points allowed on their own mostly say who was on the schedule. So every
  position's points are read as three parts added together: the league average,
  what that offense usually gets there, and what the defense changes. The
  defenses' part is the rating: +2.0 at RB means running backs, all of a
  team's together, score about 2 more than usual against it.

  The two parts are fitted by turns, each pulled towards zero by `shrink`
  games' worth of average. That is what makes the number honest rather than
  just the order: with the shrinkage in config, a defense rated +2 gave up
  about 2 more in its next game (priv/calibration/matchup_backtest.py).

  The same test is why there is no "last five games" rating: it predicted the
  next game worse than the whole season at every position.

  Pure. Weeks in (`WeeklyUsage.weeks/2`'s shape), one map per defense out.
  """

  alias SleeperPlayerApi.Intel.Projections

  @positions ~w(QB RB WR TE)
  @rounds 20
  @default_shrink %{"QB" => 16, "RB" => 16, "WR" => 24, "TE" => 24}

  @doc "The positions rated, in lineup order."
  def positions, do: @positions

  @doc "How many average games each rating is pulled towards zero by, from config."
  def shrink do
    :sleeper_player_api
    |> Application.get_env(__MODULE__, [])
    |> Keyword.get(:shrink, @default_shrink)
  end

  @doc """
  One entry per defense, by team: `%{team, games, ratings}`, where `ratings`
  maps a position to `%{adjusted, allowed, average, rank}`. `adjusted` is points
  against average, `allowed` the plain points a game, and `rank` 1 is the
  defense that gives up the most.
  """
  @spec rate([map], map) :: [map]
  def rate(weeks, scoring) do
    games = team_games(weeks, scoring)
    by_position = Map.new(@positions, &{&1, rate_position(games, &1)})

    games
    |> Enum.frequencies_by(& &1.defense)
    |> Enum.sort()
    |> Enum.map(fn {team, count} ->
      %{
        team: team,
        games: count,
        ratings: Map.new(@positions, &{&1, by_position[&1][team]})
      }
    end)
  end

  # One row per offense per game, with the points each of its position groups
  # scored. A group that scored nothing is a zero and not a missing row: the
  # defense did hold it to nothing.
  defp team_games(weeks, scoring) do
    weeks
    |> Enum.reject(&(&1.opponent == ""))
    |> Enum.group_by(&{&1.week, &1.team, &1.opponent})
    |> Enum.map(fn {{_week, offense, defense}, players} ->
      points =
        Enum.reduce(players, Map.new(@positions, &{&1, 0.0}), fn player, sums ->
          scored = Projections.projected_points(player.actual, scoring)
          Map.update(sums, player.position, scored, &(&1 + scored))
        end)

      %{offense: offense, defense: defense, points: points}
    end)
  end

  defp rate_position([], _position), do: %{}

  defp rate_position(games, position) do
    rows = Enum.map(games, &{&1.offense, &1.defense, &1.points[position]})
    average = rows |> Enum.map(&elem(&1, 2)) |> mean()
    allowed = rows |> Enum.group_by(&elem(&1, 1), &elem(&1, 2)) |> Map.new(&mean_of/1)

    adjusted = fit(rows, average, shrink()[position])

    adjusted
    |> Enum.sort_by(fn {team, value} -> {-value, team} end)
    |> Enum.with_index(1)
    |> Map.new(fn {{team, value}, rank} ->
      {team, %{adjusted: value, allowed: allowed[team], average: average, rank: rank}}
    end)
  end

  # Alternates: what is left of each offense's points once the defenses are
  # taken out, then what is left of each defense's once the offenses are.
  defp fit(rows, average, shrink) do
    Enum.reduce(1..@rounds, %{}, fn _round, defenses ->
      offenses =
        effects(rows, 0, shrink, fn {_, d, points} -> points - average - (defenses[d] || 0.0) end)

      effects(rows, 1, shrink, fn {o, _, points} -> points - average - offenses[o] end)
    end)
  end

  defp effects(rows, side, shrink, left_over) do
    rows
    |> Enum.group_by(&elem(&1, side), left_over)
    |> Map.new(fn {team, values} -> {team, Enum.sum(values) / (length(values) + shrink)} end)
  end

  defp mean_of({team, values}), do: {team, mean(values)}
  defp mean(values), do: Enum.sum(values) / length(values)

  @doc """
  Each team's games still to play, soonest first, from Sleeper's season
  schedule: `%{team => [%{week, opponent, home}]}`. A game counts as played
  once it has kicked off.
  """
  @spec upcoming([map]) :: %{String.t() => [map]}
  def upcoming(schedule) do
    schedule
    |> Enum.filter(&(&1["status"] == "pre_game"))
    |> Enum.sort_by(& &1["week"])
    |> Enum.flat_map(fn game ->
      [
        {game["home"], %{week: game["week"], opponent: game["away"], home: true}},
        {game["away"], %{week: game["week"], opponent: game["home"], home: false}}
      ]
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end
end
