defmodule SleeperPlayerApiWeb.LeagueSignalController do
  use SleeperPlayerApiWeb, :controller

  alias SleeperPlayerApi.Intel.{LeagueSnapshot, UsageSignals, WeeklyUsage}
  alias SleeperPlayerApi.Tasks.RefreshWeeklyUsage

  action_fallback SleeperPlayerApiWeb.FallbackController

  @doc """
  `GET /api/v1/leagues/:league_id/signals` - every rostered player's points
  against what his workload was worth, scored by this league's settings, with
  the ones far enough apart flagged `buy` or `sell` (`Intel.UsageSignals`).
  Flagged free agents are included too, with a null `rosterId`.

  Starts from the same `Intel.LeagueSnapshot` as `/rankings`. Out of season it
  answers with the last season played, and `season` and `week` say which.
  """
  def show(conn, %{"league_id" => league_id}) do
    with {:ok, snapshot} <- LeagueSnapshot.load(league_id),
         season when is_integer(season) <- RefreshWeeklyUsage.ensure(),
         {week, stored_at} <- WeeklyUsage.coverage(season) do
      owners =
        for roster <- snapshot.rosters, id <- roster["players"] || [], into: %{} do
          {id, roster["roster_id"]}
        end

      players =
        season
        |> WeeklyUsage.weeks()
        |> UsageSignals.analyze(snapshot.league["scoring_settings"] || %{}, week)
        |> Enum.filter(&(&1.flag || Map.has_key?(owners, &1.player_id)))

      render(conn, :show,
        snapshot: snapshot,
        season: season,
        week: week,
        stored_at: stored_at,
        owners: owners,
        players: players
      )
    else
      nil -> {:error, :no_usage}
      error -> error
    end
  end
end
