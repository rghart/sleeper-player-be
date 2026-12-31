defmodule SleeperPlayerApi.Tasks.RefreshWeeklyUsage do
  @moduledoc """
  Stores the season's weekly usage and expected points from nflverse, for the
  usage signals (docs/dynasty-engine.md, M6).

  Two downloads (4.5MB and 2MB) and the id crosswalk. Runs nightly (see the
  Quantum jobs in `config/config.exs`), and on demand through `ensure/0` the
  first time anything asks, so a deploy does not have to wait for the job.

      SleeperPlayerApi.Tasks.RefreshWeeklyUsage.refresh()
      SleeperPlayerApi.Tasks.RefreshWeeklyUsage.refresh(2026)
  """

  require Logger

  alias SleeperPlayerApi.Client.{Nflverse, Sleeper}
  alias SleeperPlayerApi.Intel.{NflverseCsv, PlayerIdCrosswalk, WeeklyUsage}

  @doc """
  The nightly job: refreshes the season being played. Before a season's first
  games nflverse has no file for it, which is a normal state from March to
  September and leaves last season's weeks in place.
  """
  @spec refresh() :: {:ok, map} | {:error, term}
  def refresh, do: refresh(current_season())

  @doc """
  Fetches `season` and replaces its stored weeks.

  Returns `{:ok, %{rows: n, unmatched: n}}`, or `{:error, reason}` with nothing
  changed. Snap counts are the one part it goes on without: a failed snap fetch
  costs the snap shares and is logged.
  """
  @spec refresh(integer) :: {:ok, map} | {:error, term}
  def refresh(season) do
    with {:ok, csv} <- Nflverse.expected_points(season),
         {:ok, ids} <- PlayerIdCrosswalk.nflverse_ids(),
         {[_ | _] = rows, unmatched} <-
           NflverseCsv.player_weeks(csv, ids.gsis, snap_shares(season, ids.pfr)),
         {:ok, count} <- WeeklyUsage.replace(season, rows) do
      Logger.info(
        "RefreshWeeklyUsage: stored #{count} player-weeks for #{season}, " <>
          "#{unmatched} had no Sleeper id"
      )

      {:ok, %{rows: count, unmatched: unmatched}}
    else
      {[], unmatched} ->
        Logger.warning("RefreshWeeklyUsage: #{season} had no usable rows; kept what was stored")
        {:error, {:empty, unmatched}}

      {:error, {:http_error, 404}} = error ->
        Logger.info("RefreshWeeklyUsage: nflverse has no #{season} file yet")
        error

      {:error, reason} = error ->
        Logger.error("RefreshWeeklyUsage: #{season} failed: #{inspect(reason)}")
        error
    end
  end

  @doc """
  The season to read, fetching one first if nothing is stored: this season, or
  last season's when this one has no games yet. Nil when neither can be had.

  Held under a lock, because the app asks for several things at once on a cold
  start and each would otherwise download and parse the files for itself.
  """
  @spec ensure() :: integer | nil
  def ensure do
    WeeklyUsage.latest_season() ||
      :global.trans({__MODULE__, self()}, fn ->
        WeeklyUsage.latest_season() || fetch_first()
      end)
  end

  defp fetch_first do
    season = current_season()

    Enum.find([season, season - 1], fn candidate ->
      match?({:ok, _}, refresh(candidate))
    end)
  end

  defp snap_shares(season, ids) do
    case Nflverse.snap_counts(season) do
      {:ok, csv} ->
        NflverseCsv.snap_shares(csv, ids)

      {:error, reason} ->
        Logger.warning("RefreshWeeklyUsage: no #{season} snap counts: #{inspect(reason)}")
        %{}
    end
  end

  # Sleeper's `season` rather than `league_season`: the second rolls over to
  # next year's leagues in the spring, when the games on file are last year's.
  defp current_season do
    with {:ok, %{"season" => season}} <- Sleeper.get("/state/nfl"),
         {year, ""} <- Integer.parse(to_string(season)) do
      year
    else
      _ -> Date.utc_today().year
    end
  end
end
