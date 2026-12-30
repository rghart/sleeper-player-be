defmodule SleeperPlayerApiWeb.LeagueDynastyScoreJSON do
  @moduledoc "Renders `Intel.DynastyScore.score/3`, camelCase like the rest of this API."

  alias SleeperPlayerApi.Intel.DynastyScore

  def show(assigns) do
    rules = DynastyScore.rules()
    ktc = Enum.find(assigns.snapshot.sources, &(&1.id == "ktc"))

    owners =
      for roster <- assigns.snapshot.rosters, id <- roster["players"] || [], into: %{} do
        {id, roster["roster_id"]}
      end

    %{
      leagueId: assigns.snapshot.league["league_id"],
      season: assigns.season,
      week: assigns.week,
      rules: %{minValue: rules.min_value, minGames: rules.min_games, cap: rules.cap},
      # What a year did to the prices of players this rated up, about the same
      # and down, on seasons it was not fitted to.
      tested: rules.tested,
      sources: [
        %{id: "ktc", provider: ktc.provider, asOf: ktc.as_of},
        %{id: "usage", provider: "nflverse:ffopportunity", asOf: assigns.stored_at}
      ],
      players: Enum.map(assigns.players, &player(&1, owners, assigns.info))
    }
  end

  defp player(p, owners, info) do
    %{
      playerId: p.player_id,
      position: p.position,
      rosterId: owners[p.player_id],
      age: info[p.player_id]["age"],
      value: round(p.value),
      score: round(p.score),
      # 0.12 is 12% over KTC.
      change: Float.round(p.change / 1, 3),
      valueRank: p.value_rank,
      scoreRank: p.score_rank,
      # "stats", or "price" when there was too little to go on and the score is
      # KTC's value unchanged.
      basis: p.basis,
      factors: Enum.map(p.factors, &factor/1)
    }
  end

  # `figure` is his and `typical` is what players at his price have: years,
  # points a game, points a game, and a change in snap share.
  defp factor(f) do
    digits = if f.id == "snap_trend", do: 3, else: 1

    %{
      id: f.id,
      figure: Float.round(f.figure / 1, digits),
      typical: Float.round(f.typical / 1, digits),
      effect: Float.round(f.effect / 1, 3)
    }
  end
end
