defmodule SleeperPlayerApiWeb.LeagueDynastyScoreController do
  use SleeperPlayerApiWeb, :controller

  alias SleeperPlayerApi.Intel
  alias SleeperPlayerApi.Intel.{DynastyScore, LeagueSnapshot, WeeklyUsage}
  alias SleeperPlayerApi.Tasks.RefreshWeeklyUsage

  action_fallback SleeperPlayerApiWeb.FallbackController

  @doc """
  `GET /api/v1/leagues/:league_id/dynasty-scores` - every player KTC prices,
  with that value moved by his age, workload, efficiency and snap trend
  (`Intel.DynastyScore`). On the league's own KTC list: 1QB or superflex, and
  its tight-end premium tier.
  """
  def show(conn, %{"league_id" => league_id}) do
    with {:ok, snapshot} <- LeagueSnapshot.load(league_id),
         season when is_integer(season) <- RefreshWeeklyUsage.ensure(),
         {week, stored_at} <- WeeklyUsage.coverage(season) do
      info = snapshot.ktc_values |> Map.keys() |> Intel.lineup_players()

      render(conn, :show,
        snapshot: snapshot,
        season: season,
        week: week,
        stored_at: stored_at,
        info: info,
        players: DynastyScore.score(snapshot.ktc_values, info, WeeklyUsage.weeks(season))
      )
    else
      nil -> {:error, :no_usage}
      error -> error
    end
  end
end
