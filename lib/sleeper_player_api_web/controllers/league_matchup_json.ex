defmodule SleeperPlayerApiWeb.LeagueMatchupJSON do
  @moduledoc "Renders `Intel.Matchups`, camelCase like the rest of this API."

  alias SleeperPlayerApi.Intel.Matchups

  def show(assigns) do
    %{
      leagueId: assigns.league_id,
      season: assigns.season,
      # The last week the ratings rest on.
      week: assigns.week,
      positions: Matchups.positions(),
      sources: [
        %{id: "usage", provider: "nflverse:ffopportunity", asOf: assigns.stored_at}
      ],
      missing: assigns.missing,
      defenses: Enum.map(assigns.defenses, &defense/1),
      upcoming: assigns.upcoming
    }
  end

  defp defense(d) do
    %{
      team: d.team,
      games: d.games,
      ratings: Map.new(d.ratings, fn {position, r} -> {position, rating(r)} end)
    }
  end

  defp rating(r) do
    %{
      # Points the whole position group scores against this defense, compared
      # with what it usually gets.
      adjusted: round1(r.adjusted),
      # Before adjusting: points allowed a game, and the league's average.
      allowed: round1(r.allowed),
      average: round1(r.average),
      # 1 gives up the most, so it is the best matchup.
      rank: r.rank
    }
  end

  defp round1(value), do: Float.round(value / 1, 1)
end
