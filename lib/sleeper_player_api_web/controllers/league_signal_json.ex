defmodule SleeperPlayerApiWeb.LeagueSignalJSON do
  @moduledoc "Renders `Intel.UsageSignals.analyze/3`, camelCase like the rest of this API."

  alias SleeperPlayerApi.Intel.UsageSignals

  # The most weeks any screen draws. The season's averages still cover all of
  # them.
  @weeks 8

  def show(assigns) do
    rules = UsageSignals.rules()

    %{
      leagueId: assigns.snapshot.league["league_id"],
      season: assigns.season,
      # The last week in the data, which is what "recent" is measured back from.
      week: assigns.week,
      rules: %{
        window: rules.window,
        minGames: rules.min_games,
        maxWeeksSince: rules.max_weeks_since,
        gap: rules.gap,
        minWorkload: rules.min_workload,
        roleChange: rules.role_change
      },
      # How the flags did in past seasons, so a caller can say how far to
      # trust one.
      tested: tested(rules.tested),
      sources: [
        %{id: "usage", provider: "nflverse:ffopportunity", asOf: assigns.stored_at},
        ktc_source(assigns.snapshot.sources)
      ],
      players:
        assigns.players
        |> Enum.sort_by(&{-(assigns.snapshot.ktc_values[&1.player_id] || 0), &1.player_id})
        |> Enum.map(&player(&1, assigns))
    }
  end

  defp ktc_source(sources) do
    ktc = Enum.find(sources, &(&1.id == "ktc"))
    %{id: "ktc", provider: ktc.provider, asOf: ktc.as_of}
  end

  defp tested(nil), do: nil

  defp tested(tested) do
    %{
      seasons: tested.seasons,
      buy: result(tested.buy),
      sell: result(tested.sell)
    }
  end

  # `peers` is what players with the same recent points but no gap went on to
  # score: some of any hot or cold streak fades by itself.
  defp result(r),
    do: %{flags: r.flags, before: r.before, after: r.after, peers: r.peers, rate: r.rate}

  defp player(p, assigns) do
    %{
      playerId: p.player_id,
      position: p.position,
      rosterId: assigns.owners[p.player_id],
      value: assigns.snapshot.ktc_values[p.player_id],
      flag: p.flag,
      # What most of the gap is: "touchdowns" or "yards_and_catches".
      driver: p.driver,
      role: p.role,
      recent: summary(p.recent),
      season: summary(p.season),
      weeks: p.weeks |> Enum.take(-@weeks) |> Enum.map(&week/1)
    }
  end

  defp summary(s) do
    %{
      games: s.games,
      points: round1(s.points),
      expected: round1(s.expected),
      gap: round1(s.gap),
      touchdowns: s.touchdowns,
      expectedTouchdowns: round1(s.expected_touchdowns),
      touchdownPoints: round1(s.touchdown_points),
      targetShare: round3(s.target_share),
      carryShare: round3(s.carry_share),
      snapShare: round3(s.snap_share)
    }
  end

  defp week(w) do
    %{week: w.week, opponent: w.opponent, points: round1(w.points), expected: round1(w.expected)}
  end

  defp round1(value), do: Float.round(value / 1, 1)

  defp round3(nil), do: nil
  defp round3(value), do: Float.round(value / 1, 3)
end
