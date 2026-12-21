defmodule SleeperPlayerApiWeb.LegacyPlayersCache do
  @moduledoc """
  The `/api/legacy/players` response, built once and kept, instead of being
  rebuilt from the database on every request.

  That endpoint is the frontend's player database: every active player, a
  few thousand of them, and the first thing the app downloads when it opens.
  Building it means loading every active player row plus four preloads
  (`team`, `position`, `status`, `fantasy_positions`), turning each into a
  map, encoding the lot as JSON and then compressing that JSON - all of it
  for an answer that only changes once a night, when
  `Tasks.GetSleeperPlayerData` pulls Sleeper's dump. Every open of the app
  paid that cost again, and several opens close together (or one open while
  a nightly job was busy with the same database) stacked it.

  What is cached is the finished response: the encoded JSON, a gzipped copy
  of it and an ETag. A request then costs an ETS lookup and a send. The
  gzipped copy matters as much as the JSON: Cowboy's compress handler would
  otherwise re-compress the same multi-megabyte body on every request.

  Kept fresh three ways:

    * the nightly dump calls `refresh/0` when it finishes, so the morning's
      first request is already fast and already current;
    * it is built once at startup, before the endpoint accepts requests, so a
      deploy does not hand the slow build to the next person to open the app;
    * entries expire after a few hours regardless, so a manual database edit
      cannot go unnoticed for longer than that. An expired entry is still
      served, and rebuilt in the background: the build took 13 seconds on
      production (2026-12-21), and nobody should wait that out for a list
      that has almost certainly not changed.

  Only a request that finds nothing at all (the startup build failed) builds
  it itself.

  Same shape as `Intel.MarketValuesCache`: an ETS table owned by a process
  that exists only to keep it alive, read directly by callers.
  """

  use GenServer

  require Logger

  alias SleeperPlayerApi.Sleeper
  alias SleeperPlayerApiWeb.PlayerJSON

  @table __MODULE__
  @key :active_players

  # Six hours. The data only changes at the 3am dump, which refreshes this
  # itself; the expiry is a backstop, not the freshness mechanism.
  @default_ttl_ms 6 * 60 * 60 * 1000

  @type entry :: %{json: binary, gzip: binary, etag: String.t()}

  def start_link(opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, __MODULE__)
    gen_opts = if name, do: [name: name], else: []
    GenServer.start_link(__MODULE__, opts, gen_opts)
  end

  @doc """
  The cached response. An expired one is returned as it is and refreshed
  behind the request; only having none at all makes the caller wait.
  """
  @spec fetch() :: entry
  def fetch do
    case lookup() do
      {:ok, entry} ->
        entry

      {:expired, entry} ->
        GenServer.cast(__MODULE__, :refresh_if_expired)
        entry

      :miss ->
        refresh()
    end
  end

  @doc """
  Rebuilds the response from the database and stores it. Returns the new
  entry. Called by the nightly player dump once it has written every player.
  """
  @spec refresh() :: entry
  def refresh do
    entry = build()
    store(entry)
    entry
  end

  @doc "Drops the cached response. Tests use this; nothing in production does."
  @spec clear() :: :ok
  def clear do
    :ets.delete_all_objects(@table)
    :ok
  rescue
    ArgumentError -> :ok
  end

  @doc false
  # Public for tests: the response exactly as the endpoint used to render it
  # per request, so the cached body is byte-for-byte what it replaced.
  @spec build() :: entry
  def build do
    json =
      PlayerJSON.legacy(%{players: Sleeper.list_active_players()})
      |> Jason.encode_to_iodata!()
      |> IO.iodata_to_binary()

    %{json: json, gzip: :zlib.gzip(json), etag: etag(json)}
  end

  defp lookup do
    case :ets.lookup(@table, @key) do
      [{@key, entry, expires_at}] ->
        if now_ms() < expires_at, do: {:ok, entry}, else: {:expired, entry}

      [] ->
        :miss
    end
  rescue
    # No table means the cache is not running (a bare application in a
    # test). A cache that is not there is a miss, not a crash.
    ArgumentError -> :miss
  end

  defp store(entry) do
    :ets.insert(@table, {@key, entry, now_ms() + ttl_ms()})
    :ok
  rescue
    ArgumentError -> :ok
  end

  # A strong validator over the uncompressed body. Both encodings of one body
  # share it, which is allowed for a strong ETag only because the controller
  # also sends `Vary: Accept-Encoding`.
  defp etag(json) do
    digest =
      :crypto.hash(:sha256, json) |> Base.url_encode64(padding: false) |> binary_part(0, 27)

    ~s("#{digest}")
  end

  @impl true
  def init(opts) do
    # `:public` because the writers are request processes and the nightly
    # task, not this one.
    :ets.new(@table, [:set, :public, :named_table, read_concurrency: true])

    # In `init`, not after it: the supervisor starts the endpoint next, so
    # holding it here is what keeps the first request from finding nothing.
    if config(:warm_on_start, true), do: try_refresh()

    {:ok, opts}
  end

  # Checked again here because every request that saw the expired entry sent
  # one of these; the first refreshes and the rest find it fresh.
  @impl true
  def handle_cast(:refresh_if_expired, state) do
    if match?({:expired, _}, lookup()), do: try_refresh()
    {:noreply, state}
  end

  # A failed build must take neither this process (and the table with it) nor
  # startup down: the entry already there, or the next request, covers it.
  defp try_refresh do
    refresh()
  rescue
    error ->
      Logger.error("Could not build the legacy players response: #{Exception.message(error)}")
  catch
    :exit, reason ->
      Logger.error("Could not build the legacy players response: #{inspect(reason)}")
  end

  defp ttl_ms, do: config(:ttl_ms, @default_ttl_ms)

  defp config(key, default) do
    Application.get_env(:sleeper_player_api, __MODULE__, []) |> Keyword.get(key, default)
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
