defmodule SleeperPlayerApiWeb.LeagueMatchupController do
  use SleeperPlayerApiWeb, :controller

  alias SleeperPlayerApi.Client.SleeperProjections
  alias SleeperPlayerApi.Intel.{LeagueSnapshot, MarketValuesCache, Matchups, WeeklyUsage}
  alias SleeperPlayerApi.Tasks.RefreshWeeklyUsage

  action_fallback SleeperPlayerApiWeb.FallbackController

  @doc """
  `GET /api/v1/leagues/:league_id/matchups` - what every defense gives up to
  each position against an average one, in this league's scoring and adjusted
  for opponent (`Intel.Matchups`), with each team's remaining games.

  The schedule is the one part it answers without: `upcoming` is then empty
  and `missing` says why.
  """
  def show(conn, %{"league_id" => league_id}) do
    with {:ok, snapshot} <- LeagueSnapshot.load(league_id),
         season when is_integer(season) <- RefreshWeeklyUsage.ensure(),
         {week, stored_at} <- WeeklyUsage.coverage(season) do
      scoring = snapshot.league["scoring_settings"] || %{}
      {upcoming, missing} = upcoming(season)

      render(conn, :show,
        league_id: league_id,
        season: season,
        week: week,
        stored_at: stored_at,
        defenses: season |> WeeklyUsage.weeks() |> Matchups.rate(scoring),
        upcoming: upcoming,
        missing: missing
      )
    else
      nil -> {:error, :no_usage}
      error -> error
    end
  end

  defp upcoming(season) do
    key = "nfl_schedule:#{season}"

    with :miss <- MarketValuesCache.get(key),
         {:ok, schedule} <- SleeperProjections.schedule(season) do
      MarketValuesCache.put(key, schedule)
      {Matchups.upcoming(schedule), []}
    else
      {:ok, schedule} ->
        {Matchups.upcoming(schedule), []}

      {:error, reason} ->
        {%{},
         [%{id: "schedule", reason: "Sleeper's schedule is unavailable: #{inspect(reason)}"}]}
    end
  end
end
