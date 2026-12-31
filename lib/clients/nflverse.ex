defmodule SleeperPlayerApi.Client.Nflverse do
  @moduledoc """
  The nflverse data releases: free CSV files published on GitHub and rebuilt
  as games finish. No key and no rate limit, but the files are whole seasons
  (2-5MB), so they are fetched by a nightly job and never per request.

  Same shape as the other clients: non-raising, tagged tuples, and a base URL
  read from Application env so tests can point it at Bypass.
  """

  @expected_url "https://github.com/ffverse/ffopportunity/releases/download/latest-data"
  @data_url "https://github.com/nflverse/nflverse-data/releases/download"

  @doc """
  ffopportunity's weekly expected points for `season`: per player-week, the
  actual stats beside what an average player would have made of the same
  targets and carries.
  """
  @spec expected_points(integer) :: {:ok, String.t()} | {:error, term}
  def expected_points(season),
    do: get(base(:ffopportunity_base_url, @expected_url) <> "/ep_weekly_#{season}.csv")

  @doc "Snap counts for `season`, per player per game."
  @spec snap_counts(integer) :: {:ok, String.t()} | {:error, term}
  def snap_counts(season),
    do: get(base(:nflverse_base_url, @data_url) <> "/snap_counts/snap_counts_#{season}.csv")

  # Production never sets either key; tests do.
  defp base(key, default), do: Application.get_env(:sleeper_player_api, key, default)

  # GitHub answers a release download with a redirect to its file host.
  defp get(url) do
    case HTTPoison.get(url, [], recv_timeout: 60_000, follow_redirect: true, max_redirect: 5) do
      {:ok, %HTTPoison.Response{status_code: status, body: body}} when status in 200..299 ->
        {:ok, body}

      {:ok, %HTTPoison.Response{status_code: status}} ->
        {:error, {:http_error, status}}

      {:error, %HTTPoison.Error{reason: reason}} ->
        {:error, {:transport_error, reason}}
    end
  end
end
