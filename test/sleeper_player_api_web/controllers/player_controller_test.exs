defmodule SleeperPlayerApiWeb.PlayerControllerTest do
  use SleeperPlayerApiWeb.ConnCase

  setup %{conn: conn} do
    {:ok, conn: put_req_header(conn, "accept", "application/json")}
  end

  describe "index" do
    test "lists all players", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/players")
      assert json_response(conn, 200)["data"] == []
    end
  end

  describe "active" do
    test "lists all active players", %{conn: conn} do
      conn = get(conn, ~p"/api/v1/players/active")
      assert json_response(conn, 200)["data"] == []
    end

    # Injury comes from Sleeper's own dump rather than from a value source, so
    # this endpoint is where the frontend reads it — see the migration.
    test "carries the injury fields the dump extracts", %{conn: conn} do
      SleeperPlayerApi.SleeperFixtures.player_fixture(%{
        injury_status: "Questionable",
        injury_body_part: "Hamstring"
      })

      assert [%{"injury_status" => "Questionable", "injury_body_part" => "Hamstring"}] =
               conn |> get(~p"/api/v1/players/active") |> json_response(200) |> Map.get("data")
    end
  end

  describe "legacy" do
    alias SleeperPlayerApiWeb.LegacyPlayersCache

    # The cache outlives a test's sandboxed database, so each test starts
    # without one and cannot see a body another test built.
    setup do
      LegacyPlayersCache.clear()
      on_exit(&LegacyPlayersCache.clear/0)
    end

    test "maps every active player by player id", %{conn: conn} do
      player = SleeperPlayerApi.SleeperFixtures.player_fixture()
      SleeperPlayerApi.SleeperFixtures.player_fixture(%{active: false})

      body = conn |> get(~p"/api/legacy/players") |> json_response(200)

      assert Map.keys(body) == [player.player_id]
      assert %{"full_name" => "some full_name"} = body[player.player_id]
    end

    # Exactly what the app reads. A field missing here breaks a screen; one
    # added here is downloaded for ~9,400 players on every first open.
    test "carries the fields the app reads and no others", %{conn: conn} do
      player = SleeperPlayerApi.SleeperFixtures.player_fixture()

      body = conn |> get(~p"/api/legacy/players") |> json_response(200)

      assert body[player.player_id] |> Map.keys() |> Enum.sort() ==
               ~w(age fantasy_positions full_name injury_body_part injury_status player_id
                  position search_first_name search_last_name search_rank team years_exp)
    end

    # The cache must change where the body comes from and nothing else: the
    # frontend parses this exactly as it parsed the per-request render.
    test "serves the same body the per-request render produced", %{conn: conn} do
      SleeperPlayerApi.SleeperFixtures.player_fixture()

      rendered =
        SleeperPlayerApiWeb.PlayerJSON.legacy(%{
          players: SleeperPlayerApi.Sleeper.list_active_players()
        })

      assert conn |> get(~p"/api/legacy/players") |> json_response(200) ==
               rendered |> Jason.encode!() |> Jason.decode!()
    end

    test "sends gzip to a client that accepts it, already compressed", %{conn: conn} do
      SleeperPlayerApi.SleeperFixtures.player_fixture()

      conn =
        conn
        |> put_req_header("accept-encoding", "gzip, deflate, br")
        |> get(~p"/api/legacy/players")

      assert get_resp_header(conn, "content-encoding") == ["gzip"]
      assert conn.status == 200
      assert %{} = conn.resp_body |> :zlib.gunzip() |> Jason.decode!()
    end

    test "sends plain JSON to a client that refuses gzip", %{conn: conn} do
      conn =
        conn
        |> put_req_header("accept-encoding", "gzip;q=0, identity")
        |> get(~p"/api/legacy/players")

      assert get_resp_header(conn, "content-encoding") == []
      assert json_response(conn, 200) == %{}
    end

    test "answers a matching If-None-Match with 304 and no body", %{conn: conn} do
      SleeperPlayerApi.SleeperFixtures.player_fixture()

      [etag] = conn |> get(~p"/api/legacy/players") |> get_resp_header("etag")

      conn = build_conn() |> put_req_header("if-none-match", etag) |> get(~p"/api/legacy/players")

      assert conn.status == 304
      assert conn.resp_body == ""
      assert get_resp_header(conn, "etag") == [etag]
    end

    # Cached means the second request does not see a player added after the
    # first - until the nightly dump refreshes it, which is the point.
    test "keeps serving the cached body until it is refreshed", %{conn: conn} do
      first = SleeperPlayerApi.SleeperFixtures.player_fixture()
      assert legacy_ids(conn) == [first.player_id]

      second = SleeperPlayerApi.SleeperFixtures.player_fixture()
      assert legacy_ids(build_conn()) == [first.player_id]

      LegacyPlayersCache.refresh()

      assert legacy_ids(build_conn()) == Enum.sort([first.player_id, second.player_id])
    end

    # The rebuild takes seconds in production, so an expired list is handed
    # over as it is and replaced behind the request that noticed.
    test "serves an expired body straight away and refreshes it in the background" do
      config = Application.get_env(:sleeper_player_api, LegacyPlayersCache)
      on_exit(fn -> Application.put_env(:sleeper_player_api, LegacyPlayersCache, config) end)
      first = SleeperPlayerApi.SleeperFixtures.player_fixture()

      Application.put_env(:sleeper_player_api, LegacyPlayersCache, ttl_ms: 0)
      LegacyPlayersCache.refresh()
      Application.put_env(:sleeper_player_api, LegacyPlayersCache, config)
      second = SleeperPlayerApi.SleeperFixtures.player_fixture()

      assert legacy_ids(build_conn()) == [first.player_id]

      # Returns once the cache has worked through the refresh it was sent.
      :sys.get_state(LegacyPlayersCache)
      assert legacy_ids(build_conn()) == Enum.sort([first.player_id, second.player_id])
    end

    test "is built before the cache finishes starting" do
      config = Application.get_env(:sleeper_player_api, LegacyPlayersCache)
      player = SleeperPlayerApi.SleeperFixtures.player_fixture()

      :ok = Supervisor.terminate_child(SleeperPlayerApi.Supervisor, LegacyPlayersCache)
      Application.put_env(:sleeper_player_api, LegacyPlayersCache, warm_on_start: true)

      on_exit(fn ->
        Application.put_env(:sleeper_player_api, LegacyPlayersCache, config)
        Supervisor.restart_child(SleeperPlayerApi.Supervisor, LegacyPlayersCache)
      end)

      {:ok, _} = Supervisor.restart_child(SleeperPlayerApi.Supervisor, LegacyPlayersCache)

      assert [{_, %{json: json}, _}] = :ets.tab2list(LegacyPlayersCache)
      assert json |> Jason.decode!() |> Map.keys() == [player.player_id]
    end
  end

  defp legacy_ids(conn) do
    conn |> get(~p"/api/legacy/players") |> json_response(200) |> Map.keys() |> Enum.sort()
  end

  #  @create_attrs %{
  #    active: true,
  #    age: 42,
  #    fantasy_positions: ["option1", "option2"],
  #    first_name: "some first_name",
  #    full_name: "some full_name",
  #    last_name: "some last_name",
  #    player_id: "some player_id",
  #    player_json: %{},
  #    position: "some position",
  #    search_first_name: "some search_first_name",
  #    search_full_name: "some search_full_name",
  #    search_last_name: "some search_last_name",
  #    search_rank: 42,
  #    status: "some status",
  #    team: "some team",
  #    years_exp: 42
  #  }
  #  @update_attrs %{
  #    active: false,
  #    age: 43,
  #    fantasy_positions: ["option1"],
  #    first_name: "some updated first_name",
  #    full_name: "some updated full_name",
  #    last_name: "some updated last_name",
  #    player_id: "some updated player_id",
  #    player_json: %{},
  #    position: "some updated position",
  #    search_first_name: "some updated search_first_name",
  #    search_full_name: "some updated search_full_name",
  #    search_last_name: "some updated search_last_name",
  #    search_rank: 43,
  #    status: "some updated status",
  #    team: "some updated team",
  #    years_exp: 43
  #  }
  #  @invalid_attrs %{active: nil, age: nil, fantasy_positions: nil, first_name: nil, full_name: nil, last_name: nil, player_id: nil, player_json: nil, position: nil, search_first_name: nil, search_full_name: nil, search_last_name: nil, search_rank: nil, status: nil, team: nil, years_exp: nil}

  #  describe "create player" do
  #    test "renders player when data is valid", %{conn: conn} do
  #      conn = post(conn, ~p"/api/players", player: @create_attrs)
  #      assert %{"id" => id} = json_response(conn, 201)["data"]
  #
  #      conn = get(conn, ~p"/api/players/#{id}")
  #
  #      assert %{
  #               "id" => ^id,
  #               "active" => true,
  #               "age" => 42,
  #               "fantasy_positions" => ["option1", "option2"],
  #               "first_name" => "some first_name",
  #               "full_name" => "some full_name",
  #               "last_name" => "some last_name",
  #               "player_id" => "some player_id",
  #               "player_json" => %{},
  #               "position" => "some position",
  #               "search_first_name" => "some search_first_name",
  #               "search_full_name" => "some search_full_name",
  #               "search_last_name" => "some search_last_name",
  #               "search_rank" => 42,
  #               "status" => "some status",
  #               "team" => "some team",
  #               "years_exp" => 42
  #             } = json_response(conn, 200)["data"]
  #    end
  #
  #    test "renders errors when data is invalid", %{conn: conn} do
  #      conn = post(conn, ~p"/api/players", player: @invalid_attrs)
  #      assert json_response(conn, 422)["errors"] != %{}
  #    end
  #  end
  #
  #  describe "update player" do
  #    setup [:create_player]
  #
  #    test "renders player when data is valid", %{conn: conn, player: %Player{id: id} = player} do
  #      conn = put(conn, ~p"/api/players/#{player}", player: @update_attrs)
  #      assert %{"id" => ^id} = json_response(conn, 200)["data"]
  #
  #      conn = get(conn, ~p"/api/players/#{id}")
  #
  #      assert %{
  #               "id" => ^id,
  #               "active" => false,
  #               "age" => 43,
  #               "fantasy_positions" => ["option1"],
  #               "first_name" => "some updated first_name",
  #               "full_name" => "some updated full_name",
  #               "last_name" => "some updated last_name",
  #               "player_id" => "some updated player_id",
  #               "player_json" => %{},
  #               "position" => "some updated position",
  #               "search_first_name" => "some updated search_first_name",
  #               "search_full_name" => "some updated search_full_name",
  #               "search_last_name" => "some updated search_last_name",
  #               "search_rank" => 43,
  #               "status" => "some updated status",
  #               "team" => "some updated team",
  #               "years_exp" => 43
  #             } = json_response(conn, 200)["data"]
  #    end
  #
  #    test "renders errors when data is invalid", %{conn: conn, player: player} do
  #      conn = put(conn, ~p"/api/players/#{player}", player: @invalid_attrs)
  #      assert json_response(conn, 422)["errors"] != %{}
  #    end
  #  end
  #
  #  describe "delete player" do
  #    setup [:create_player]
  #
  #    test "deletes chosen player", %{conn: conn, player: player} do
  #      conn = delete(conn, ~p"/api/players/#{player}")
  #      assert response(conn, 204)
  #
  #      assert_error_sent 404, fn ->
  #        get(conn, ~p"/api/players/#{player}")
  #      end
  #    end
  #  end
  #
  #  defp create_player(_) do
  #    player = player_fixture()
  #    %{player: player}
  #  end
end
