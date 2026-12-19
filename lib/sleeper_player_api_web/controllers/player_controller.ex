defmodule SleeperPlayerApiWeb.PlayerController do
  use SleeperPlayerApiWeb, :controller

  alias SleeperPlayerApi.Sleeper
  alias SleeperPlayerApi.Sleeper.Player
  alias SleeperPlayerApiWeb.LegacyPlayersCache

  action_fallback SleeperPlayerApiWeb.FallbackController

  def index(conn, _params) do
    players = Sleeper.list_players()
    render(conn, :index, players: players)
  end

  def active(conn, _params) do
    players = Sleeper.list_active_players()
    render(conn, :active, players: players)
  end

  # The app's player database, served from `LegacyPlayersCache` rather than
  # rebuilt per request - see that module for why. The body is exactly what
  # `PlayerJSON.legacy/1` renders; only where it comes from has changed.
  #
  # Sent already gzipped to any client that accepts it (every browser does).
  # Cowboy's compress handler leaves a response alone once it carries a
  # `content-encoding`, so this does not get compressed a second time.
  #
  # The ETag lets a browser that already holds the body revalidate it with a
  # 304 instead of downloading it again, and the short max-age lets it skip
  # even that for a few minutes. Both are safe because the body only changes
  # at the nightly dump.
  def legacy(conn, _params) do
    %{json: json, gzip: gzip, etag: etag} = LegacyPlayersCache.fetch()

    conn =
      conn
      |> put_resp_header("etag", etag)
      |> put_resp_header("cache-control", "public, max-age=300")
      |> add_vary("accept-encoding")
      |> put_resp_content_type("application/json")

    cond do
      etag_matches?(conn, etag) ->
        send_resp(conn, 304, "")

      accepts_gzip?(conn) ->
        conn
        |> put_resp_header("content-encoding", "gzip")
        |> send_resp(200, gzip)

      true ->
        send_resp(conn, 200, json)
    end
  end

  # Appended rather than put: CORSPlug has already set `vary: origin` on
  # this response, and overwriting it would let a cache hand one origin's
  # CORS headers to another.
  defp add_vary(conn, value) do
    case get_resp_header(conn, "vary") do
      [] -> put_resp_header(conn, "vary", value)
      existing -> put_resp_header(conn, "vary", Enum.join(existing ++ [value], ", "))
    end
  end

  defp etag_matches?(conn, etag) do
    conn
    |> get_req_header("if-none-match")
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.map(&(&1 |> String.trim() |> String.replace_prefix("W/", "")))
    |> Enum.any?(&(&1 == etag or &1 == "*"))
  end

  defp accepts_gzip?(conn) do
    conn
    |> get_req_header("accept-encoding")
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.any?(&gzip_allowed?/1)
  end

  # `gzip`, `gzip;q=0.8` and the like, but not `gzip;q=0`, which is a client
  # saying it does *not* accept gzip.
  defp gzip_allowed?(coding) do
    [name | params] = coding |> String.downcase() |> String.split(";") |> Enum.map(&String.trim/1)

    name == "gzip" and not Enum.any?(params, &Regex.match?(~r/^q\s*=\s*0(\.0{0,3})?$/, &1))
  end

  def show(conn, %{"id" => id}) do
    player = Sleeper.get_player!(id)
    render(conn, :show, player: player)
  end

  def create(conn, %{"player" => player_params}) do
    with {:ok, %Player{} = player} <- Sleeper.create_player(player_params) do
      conn
      |> put_status(:created)
      |> put_resp_header("location", ~p"/api/v1/players/#{player}")
      |> render(:show, player: player)
    end
  end

  def update(conn, %{"id" => id, "player" => player_params}) do
    player = Sleeper.get_player!(id)

    with {:ok, %Player{} = player} <- Sleeper.update_player(player, player_params) do
      render(conn, :show, player: player)
    end
  end

  def delete(conn, %{"id" => id}) do
    player = Sleeper.get_player!(id)

    with {:ok, %Player{}} <- Sleeper.delete_player(player) do
      send_resp(conn, :no_content, "")
    end
  end
end
