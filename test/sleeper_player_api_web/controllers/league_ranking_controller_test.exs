defmodule SleeperPlayerApiWeb.LeagueRankingControllerTest do
  # Points the Sleeper, projections and FantasyCalc clients at Bypass through
  # shared Application env, so not async.
  use SleeperPlayerApiWeb.ConnCase, async: false

  alias SleeperPlayerApi.Intel
  alias SleeperPlayerApi.Intel.{LeagueSnapshotCache, MarketValuesCache, WeeklyUsage}
  alias SleeperPlayerApi.Repo
  alias SleeperPlayerApi.Sleeper.{FantasyPositions, Player, Position}

  @league "424242"

  # Three teams, one player per position each. Team 1 is strong, team 3 weak,
  # and team 2 holds team 3's 2027 1st, which should therefore price early.
  @teams %{
    1 => %{"QB" => "101", "RB" => "102", "WR" => "103", "TE" => "104"},
    2 => %{"QB" => "201", "RB" => "202", "WR" => "203", "TE" => "204"},
    3 => %{"QB" => "301", "RB" => "302", "WR" => "303", "TE" => "304"}
  }
  @strength %{1 => 9000.0, 2 => 6000.0, 3 => 3000.0}

  setup do
    sleeper = Bypass.open()
    projections = Bypass.open()
    fantasy_calc = Bypass.open()

    for {key, bypass} <- [
          sleeper_base_url: sleeper,
          sleeper_projections_base_url: projections,
          fantasy_calc_base_url: fantasy_calc
        ] do
      Application.put_env(:sleeper_player_api, key, "http://localhost:#{bypass.port}")
    end

    MarketValuesCache.clear()
    LeagueSnapshotCache.clear()

    on_exit(fn ->
      for key <- [:sleeper_base_url, :sleeper_projections_base_url, :fantasy_calc_base_url] do
        Application.delete_env(:sleeper_player_api, key)
      end

      MarketValuesCache.clear()
      LeagueSnapshotCache.clear()
    end)

    {:ok, sleeper: sleeper, projections: projections, fantasy_calc: fantasy_calc}
  end

  defp position(abbreviation) do
    Repo.get_by(Position, abbreviation: abbreviation) ||
      Repo.insert!(%Position{abbreviation: abbreviation})
  end

  defp seed_player(player_id, abbreviation, opts \\ []) do
    pos = position(abbreviation)

    player =
      Repo.insert!(%Player{
        id: String.to_integer(player_id),
        player_id: player_id,
        full_name: "P #{player_id}",
        player_json: "{}",
        first_name: "P",
        last_name: player_id,
        search_first_name: "p",
        search_last_name: player_id,
        search_full_name: "p #{player_id}",
        position_id: pos.id,
        active: Keyword.get(opts, :active, true),
        injury_status: Keyword.get(opts, :injury_status),
        age: Keyword.get(opts, :age)
      })

    Repo.insert!(%FantasyPositions{player_id: player.id, position_id: pos.id})
    player
  end

  defp value_row(player_id, source, value) do
    %{
      player_id: String.to_integer(player_id),
      source: source,
      value: value,
      overall_rank: 1,
      position_rank: 1,
      roster_percent: nil,
      trade_frequency: nil,
      draft_year: nil,
      as_of: DateTime.utc_now() |> DateTime.truncate(:second)
    }
  end

  defp seed_values(sources) do
    for {roster_id, players} <- @teams, {_pos, id} <- players, source <- sources do
      value_row(id, source, @strength[roster_id])
    end
    |> Intel.upsert_player_values()

    if "keeptradecut:sf" in sources do
      for round <- 1..2,
          {tier, value} <- [{"early", 5000.0}, {"mid", 3000.0}, {"late", 2000.0}] do
        %{
          season: 2027,
          round: round,
          tier: tier,
          source: "keeptradecut:sf",
          value: value / round,
          overall_rank: nil,
          position_rank: nil,
          as_of: DateTime.utc_now() |> DateTime.truncate(:second)
        }
      end
      |> Intel.upsert_draft_pick_values()
    end
  end

  defp seed_players do
    for {_roster, players} <- @teams, {pos, id} <- players, do: seed_player(id, pos)
  end

  defp league(overrides) do
    Map.merge(
      %{
        "league_id" => @league,
        "name" => "Test League",
        "season" => "2026",
        "status" => "in_season",
        "total_rosters" => 12,
        "roster_positions" => ["QB", "RB", "WR", "TE", "SUPER_FLEX", "BN"],
        "scoring_settings" => %{"rec" => 1.0, "rec_yd" => 0.1, "rush_yd" => 0.1, "rush_td" => 6.0},
        "settings" => %{"type" => 2, "draft_rounds" => 2, "playoff_week_start" => 15}
      },
      overrides
    )
  end

  defp rosters do
    for {roster_id, players} <- @teams do
      %{
        "roster_id" => roster_id,
        "owner_id" => "u#{roster_id}",
        "players" => Map.values(players),
        "reserve" => [],
        "taxi" => [],
        "settings" => %{"wins" => 0, "losses" => 0, "ties" => 0, "fpts" => 0}
      }
    end
  end

  defp stub_sleeper(bypass, opts \\ []) do
    responses = %{
      "/league/#{@league}" => {200, Keyword.get(opts, :league, league(%{}))},
      "/league/#{@league}/rosters" => {200, rosters()},
      "/league/#{@league}/users" =>
        {200, for(id <- 1..3, do: %{"user_id" => "u#{id}", "display_name" => "Manager #{id}"})},
      "/league/#{@league}/drafts" =>
        {200, [%{"season" => "2026", "status" => "complete", "type" => "linear"}]},
      "/league/#{@league}/traded_picks" =>
        Keyword.get(
          opts,
          :traded_picks,
          {200, [%{"season" => "2027", "round" => 1, "roster_id" => 3, "owner_id" => 2}]}
        )
    }

    for {path, {status, body}} <- responses do
      Bypass.stub(bypass, "GET", path, fn conn ->
        Plug.Conn.resp(conn, status, Jason.encode!(body))
      end)
    end
  end

  defp projection_rows do
    for {roster_id, players} <- @teams, {_pos, id} <- players do
      %{
        "player_id" => id,
        "last_modified" => 1_790_754_624_517,
        "stats" => %{
          "rec" => 100 - roster_id * 20,
          "rec_yd" => 1000,
          "adp_2qb" => roster_id * 10.0
        }
      }
    end
  end

  defp stub_projections(bypass) do
    Bypass.expect_once(bypass, "GET", "/projections/nfl/2026", fn conn ->
      Plug.Conn.resp(conn, 200, Jason.encode!(projection_rows()))
    end)
  end

  defp team(body, roster_id), do: Enum.find(body["teams"], &(&1["rosterId"] == roster_id))

  describe "GET /api/v1/leagues/:league_id/rankings" do
    setup %{sleeper: sleeper, projections: projections} do
      seed_players()
      seed_values(["keeptradecut:sf", "fantasycalc"])
      stub_sleeper(sleeper)
      stub_projections(projections)
      :ok
    end

    test "ranks every team on every source, best first", %{conn: conn} do
      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      assert length(body["teams"]) == 3
      assert Enum.map(body["teams"], & &1["rosterId"]) == [1, 2, 3]
      assert team(body, 1)["rank"]["now"] == 1
      assert team(body, 3)["rank"] == %{"now" => 3, "future" => 3}
      # Everyone starts their whole roster, so Future is pick capital alone,
      # and team 2 is the only one that has bought any.
      assert team(body, 2)["rank"]["future"] == 1
      assert team(body, 1)["name"] == "Manager 1"

      assert team(body, 1)["now"] |> Map.keys() |> Enum.sort() ==
               ~w(adp blend fc ktc proj)

      assert team(body, 1)["tier"] in ~w(contender all-in)
      assert Enum.map(body["sources"], & &1["id"]) == ~w(ktc fc projections)
      assert body["missing"] == []
      assert length(body["tiers"]) == 5

      assert body["thresholds"] == %{
               "strongNow" => 0.5,
               "weakNow" => -0.5,
               "allInFuture" => -0.5,
               "rebuildingFuture" => 0,
               "rebuildingPicks" => 0
             }
    end

    test "prices a weak team's traded 1st as early, for the team that holds it", %{conn: conn} do
      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      picks = team(body, 2)["futureDetail"]["picks"]

      assert %{"basis" => "projected", "tier" => "early", "value" => 5000.0} =
               Enum.find(picks, &(&1["round"] == 1 and &1["originalRosterId"] == 3))

      # Holding a pick bought from someone else is net pick capital; holding
      # only your own is neutral.
      assert team(body, 2)["netPickValue"] > 0
      assert team(body, 1)["netPickValue"] == 0
    end

    test "fetches a season's projections once, then reads them from the table", %{conn: conn} do
      # `stub_projections/1` is `expect_once`: a second fetch would fail it.
      conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)
      body = build_conn() |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      assert length(Intel.projections(2026)) == 12
      assert %{"provider" => "sleeper", "asOf" => "2026-09-30T" <> _} = List.last(body["sources"])
    end

    test "states the format gaps the market does not price", %{conn: conn, sleeper: sleeper} do
      stub_sleeper(sleeper,
        league:
          league(%{
            "roster_positions" => ["QB", "QB", "RB", "WR", "TE", "SUPER_FLEX", "BN"],
            "scoring_settings" => %{"rec" => 1.0, "bonus_rec_te" => 0.5}
          })
      )

      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      assert body["format"]["numQbs"] == 3
      assert body["format"]["tePremium"] == 0.5
      assert Enum.map(body["notes"], & &1["code"]) == ~w(qb_count_unpriced te_premium_unpriced)
    end
  end

  test "a league that has not drafted still ranks on projections, all at zero", %{
    conn: conn,
    sleeper: sleeper,
    projections: projections
  } do
    # Nobody is rostered, so no projection rows are read - which is not the
    # same as projections being unavailable, and must not be reported as it.
    seed_players()
    seed_values(["keeptradecut:sf", "fantasycalc"])
    stub_sleeper(sleeper)

    Bypass.stub(sleeper, "GET", "/league/#{@league}/rosters", fn conn ->
      empty = Enum.map(rosters(), &Map.put(&1, "players", []))
      Plug.Conn.resp(conn, 200, Jason.encode!(empty))
    end)

    stub_projections(projections)

    body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

    assert body["missing"] == []
    assert "projections" in Enum.map(body["sources"], & &1["id"])
    assert team(body, 1)["now"]["proj"] == 0
  end

  describe "KTC TE premium" do
    setup %{sleeper: sleeper, projections: projections} do
      seed_players()
      seed_values(["keeptradecut:sf", "fantasycalc"])
      # Team 3's tight end is worth far more under KTC's TE+ tier.
      Intel.upsert_player_values([value_row("304", "keeptradecut:sf:tep", 20_000.0)])
      stub_projections(projections)
      {:ok, sleeper: sleeper}
    end

    test "a TE-premium league is priced on KTC's matching tier", %{conn: conn, sleeper: sleeper} do
      stub_sleeper(sleeper,
        league: league(%{"scoring_settings" => %{"rec" => 1.0, "bonus_rec_te" => 0.5}})
      )

      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      assert hd(body["sources"])["provider"] == "keeptradecut:sf:tep"
      te = team(body, 3)["lineups"]["ktc"]["starters"] |> Enum.find(&(&1["slot"] == "TE"))
      assert te["value"] == 20_000.0

      assert Enum.find(body["notes"], &(&1["code"] == "te_premium_unpriced"))["detail"] =~
               "TE+ tier"
    end

    test "prices on KTC's blended value once it is stored", %{conn: conn, sleeper: sleeper} do
      # Every player stored on the blend too, team 1's QB valued differently.
      for {roster_id, players} <- @teams, {_pos, id} <- players do
        value = if id == "101", do: 1.0, else: @strength[roster_id]
        Intel.upsert_player_values([value_row(id, "keeptradecut:sf:blend", value)])
      end

      stub_sleeper(sleeper)

      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      assert hd(body["sources"])["provider"] == "keeptradecut:sf:blend"
      qb = team(body, 1)["lineups"]["ktc"]["starters"] |> Enum.find(&(&1["slot"] == "QB"))
      assert qb["value"] == 1.0
    end

    test "a league without one keeps the base list", %{conn: conn, sleeper: sleeper} do
      stub_sleeper(sleeper)

      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      assert hd(body["sources"])["provider"] == "keeptradecut:sf"
      te = team(body, 3)["lineups"]["ktc"]["starters"] |> Enum.find(&(&1["slot"] == "TE"))
      assert te["value"] == 3000.0
    end
  end

  describe "M2: windows, weaknesses and sells" do
    setup %{sleeper: sleeper, projections: projections} do
      # Team 3's running back is 28, past the RB cliff of 26; everyone else
      # is young.
      for {roster, players} <- @teams, {pos, id} <- players do
        seed_player(id, pos, age: if(roster == 3 and pos == "RB", do: 28, else: 23))
      end

      seed_values(["keeptradecut:sf", "fantasycalc"])
      stub_sleeper(sleeper)
      stub_projections(projections)
      :ok
    end

    test "/rankings gives every team its window, with the aged share of its lineup", %{conn: conn} do
      body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

      strong = team(body, 1)["window"]
      assert strong["tier"] == team(body, 1)["tier"]
      assert strong["agedShare"] == 0
      assert strong["aging"] == false
      assert strong["agingShareThreshold"] == 0.25
      assert strong["agedShareSource"] == "proj"

      # A quarter of team 3's lineup value is its 28-year-old RB, but it is
      # not contending, so "aging" is not answered for it.
      weak = team(body, 3)["window"]
      assert weak["agedShare"] == 0.25
      assert weak["aging"] == nil
    end

    test "/weaknesses lists each team's groups against the league", %{conn: conn} do
      body = conn |> get(~p"/api/v1/leagues/#{@league}/weaknesses") |> json_response(200)

      assert body["threshold"] == 0.5
      assert Enum.map(body["sources"], & &1["id"]) == ~w(ktc fc projections)

      strong = team(body, 1)
      assert Enum.map(strong["groups"], & &1["group"]) == ~w(QB RB WR TE FLEX)
      assert "QB" in strong["surpluses"]
      assert team(body, 3)["deficits"] |> Enum.member?("QB")

      qb = Enum.find(strong["groups"], &(&1["group"] == "QB"))
      assert qb["ktcValue"] == 9000.0
      assert qb["leagueMedianKtc"] == 6000.0
      assert qb["bySource"] |> Map.keys() |> Enum.sort() == ~w(adp fc ktc proj)
    end

    test "/sells lists a non-contender's player past his cliff, with the rules it used", %{
      conn: conn
    } do
      body = conn |> get(~p"/api/v1/leagues/#{@league}/sells") |> json_response(200)

      assert body["rules"]["ageCutoffs"]["RB"] == 26
      assert body["rules"]["minValue"] == 2500

      # Only teams that are not contending are listed.
      refute Enum.any?(body["teams"], &(&1["tier"] in ["contender", "all-in"]))

      assert %{
               "candidates" => [
                 %{"playerId" => "302", "age" => 28, "cutoff" => 26, "value" => 3000.0}
               ]
             } = team(body, 3)
    end

    test "three endpoints in a row read Sleeper once", %{conn: conn, sleeper: sleeper} do
      {:ok, counter} = Agent.start_link(fn -> 0 end)

      Bypass.stub(sleeper, "GET", "/league/#{@league}", fn conn ->
        Agent.update(counter, &(&1 + 1))
        Plug.Conn.resp(conn, 200, Jason.encode!(league(%{})))
      end)

      for path <- ~w(rankings weaknesses sells) do
        build_conn() |> get("/api/v1/leagues/#{@league}/#{path}") |> json_response(200)
      end

      assert Agent.get(counter, & &1) == 1
      _ = conn
    end
  end

  # Four weeks each for team 1's running back (real volume, no points for it),
  # team 2's receiver (level) and a free agent (points past his volume).
  defp seed_weeks do
    rows =
      for week <- 13..16,
          {id, position, team, opponent, actual, expected} <- [
            {"102", "RB", "NYJ", "NE", %{"rec_yd" => 40}, %{"rec_yd" => 120}},
            {"203", "WR", "DAL", "NYG", %{"rec" => 6}, %{"rec" => 6}},
            {"999", "WR", "SF", "LAR", %{"rec" => 14}, %{"rec" => 9}}
          ] do
        %{
          season: 2026,
          week: week,
          player_id: id,
          position: position,
          team: team,
          opponent: opponent,
          actual: actual,
          expected: expected,
          target_share: 0.2,
          carry_share: nil,
          snap_share: 0.7
        }
      end

    {:ok, 12} = WeeklyUsage.replace(2026, rows)
  end

  describe "M6: usage signals" do
    setup %{sleeper: sleeper, projections: projections} do
      seed_players()
      seed_values(["keeptradecut:sf", "fantasycalc"])
      stub_sleeper(sleeper)
      stub_projections(projections)
      :ok
    end

    test "/signals flags rostered players and free agents, in the league's scoring", %{conn: conn} do
      seed_weeks()
      body = conn |> get(~p"/api/v1/leagues/#{@league}/signals") |> json_response(200)

      assert %{"season" => 2026, "week" => 16} = body
      assert body["rules"]["window"] == 4
      assert body["tested"]["buy"]["flags"] > 0
      assert Enum.map(body["sources"], & &1["id"]) == ~w(usage ktc)

      # Best by KTC first; the free agent has no value and comes last.
      assert Enum.map(body["players"], & &1["playerId"]) == ~w(102 203 999)
      [buy, level, sell] = body["players"]

      assert %{"flag" => "buy", "driver" => "yards_and_catches", "rosterId" => 1} = buy
      # 0.1 a yard, from the league's own settings.
      assert %{"games" => 4, "points" => 4.0, "expected" => 12.0, "gap" => -8.0} = buy["recent"]
      assert buy["value"] == 9000.0
      assert List.last(buy["weeks"])["opponent"] == "NE"

      assert %{"flag" => nil, "driver" => nil} = level
      assert %{"flag" => "sell", "rosterId" => nil, "value" => nil} = sell
    end

    test "/signals fetches the season itself the first time", %{conn: conn, sleeper: sleeper} do
      Bypass.stub(sleeper, "GET", "/state/nfl", &Plug.Conn.resp(&1, 200, ~s({"season":"2026"})))
      serve_nflverse(sleeper, 200)

      body = conn |> get(~p"/api/v1/leagues/#{@league}/signals") |> json_response(200)

      # Nobody in the fixture is on these rosters, so only the flagged show.
      assert body["week"] == 16
      assert "8155" in Enum.map(body["players"], & &1["playerId"])
    end

    test "/signals is a 503 when no usage is stored and none can be fetched", %{
      conn: conn,
      sleeper: sleeper
    } do
      Bypass.stub(sleeper, "GET", "/state/nfl", &Plug.Conn.resp(&1, 200, ~s({"season":"2026"})))
      serve_nflverse(sleeper, 404)

      assert %{"errors" => %{"detail" => "no weekly usage" <> _}} =
               conn |> get(~p"/api/v1/leagues/#{@league}/signals") |> json_response(503)
    end
  end

  describe "M6: matchups" do
    setup %{sleeper: sleeper, projections: projections} do
      seed_players()
      seed_values(["keeptradecut:sf", "fantasycalc"])
      stub_sleeper(sleeper)
      stub_projections(projections)
      seed_weeks()
      :ok
    end

    test "/matchups rates defenses by position, with the games still to play", %{
      conn: conn,
      projections: projections
    } do
      Bypass.stub(projections, "GET", "/schedule/nfl/regular/2026", fn conn ->
        game = %{"week" => 17, "home" => "DAL", "away" => "NYG", "status" => "pre_game"}
        Plug.Conn.resp(conn, 200, Jason.encode!([game]))
      end)

      body = conn |> get(~p"/api/v1/leagues/#{@league}/matchups") |> json_response(200)

      assert %{"season" => 2026, "week" => 16, "missing" => []} = body
      assert Enum.map(body["defenses"], & &1["team"]) == ~w(LAR NE NYG)

      # San Francisco's receivers caught 14 a game on the Rams.
      rams = hd(body["defenses"])
      assert rams["games"] == 4
      assert %{"rank" => 1, "allowed" => 14.0} = rams["ratings"]["WR"]

      assert body["upcoming"]["DAL"] == [%{"week" => 17, "opponent" => "NYG", "home" => true}]
    end

    test "/matchups still rates without a schedule, and says so", %{
      conn: conn,
      projections: projections
    } do
      Bypass.stub(projections, "GET", "/schedule/nfl/regular/2026", fn conn ->
        Plug.Conn.resp(conn, 500, "")
      end)

      body = conn |> get(~p"/api/v1/leagues/#{@league}/matchups") |> json_response(200)

      assert body["upcoming"] == %{}
      assert [%{"id" => "schedule"}] = body["missing"]
      assert length(body["defenses"]) == 3
    end
  end

  describe "M6: dynasty scores" do
    setup %{sleeper: sleeper, projections: projections} do
      for {_roster, players} <- @teams, {pos, id} <- players, do: seed_player(id, pos, age: 23)
      seed_values(["keeptradecut:sf", "fantasycalc"])
      stub_sleeper(sleeper)
      stub_projections(projections)
      :ok
    end

    test "/dynasty-scores moves a KTC value and says why", %{conn: conn} do
      rows =
        for week <- 1..8 do
          %{
            season: 2026,
            week: week,
            player_id: "203",
            position: "WR",
            team: "DAL",
            opponent: "NYG",
            actual: %{"rec" => 20},
            expected: %{"rec" => 18},
            target_share: 0.3,
            carry_share: nil,
            snap_share: 0.9
          }
        end

      {:ok, 8} = WeeklyUsage.replace(2026, rows)
      body = conn |> get(~p"/api/v1/leagues/#{@league}/dynasty-scores") |> json_response(200)

      assert length(body["players"]) == 12
      assert body["tested"]["up"]["kept"] > body["tested"]["down"]["kept"]

      receiver = Enum.find(body["players"], &(&1["playerId"] == "203"))
      assert %{"basis" => "stats", "value" => 6000, "rosterId" => 2, "age" => 23} = receiver
      assert receiver["change"] > 0
      assert receiver["score"] > 6000
      assert Enum.map(receiver["factors"], & &1["id"]) == ~w(age workload efficiency snap_trend)

      # Everyone else has not played, and keeps KTC's number.
      passer = Enum.find(body["players"], &(&1["playerId"] == "101"))
      assert %{"basis" => "price", "value" => 9000, "score" => 9000, "factors" => []} = passer
    end
  end

  # The nflverse files from the Sleeper stub's port, since any base URL will do.
  defp serve_nflverse(bypass, status) do
    base = "http://localhost:#{bypass.port}"
    dir = "test/support/fixtures/nflverse"

    for {key, value} <- [
          ffopportunity_base_url: base,
          nflverse_base_url: base,
          player_id_crosswalk_url: base <> "/db_playerids.csv"
        ] do
      Application.put_env(:sleeper_player_api, key, value)
      on_exit(fn -> Application.delete_env(:sleeper_player_api, key) end)
    end

    for season <- [2025, 2026],
        path <- ["/ep_weekly_#{season}.csv", "/snap_counts/snap_counts_#{season}.csv"] do
      file = path |> Path.basename() |> String.replace("2025", "2026")

      Bypass.stub(bypass, "GET", path, fn conn ->
        Plug.Conn.resp(conn, status, File.read!(Path.join(dir, file)))
      end)
    end

    Bypass.stub(bypass, "GET", "/db_playerids.csv", fn conn ->
      Plug.Conn.resp(conn, 200, File.read!(Path.join(dir, "db_playerids.csv")))
    end)
  end

  describe "GET /api/v1/leagues/:league_id/trade-ideas" do
    setup %{sleeper: sleeper, projections: projections} do
      seed_players()
      seed_values(["keeptradecut:sf", "fantasycalc"])
      stub_sleeper(sleeper)
      stub_projections(projections)
      :ok
    end

    test "answers in the default mode with ideas' market and season numbers", %{conn: conn} do
      body =
        conn |> get(~p"/api/v1/leagues/#{@league}/trade-ideas?user_id=u1") |> json_response(200)

      assert body["mode"] == "window"
      assert body["nowSource"] == "proj"
      assert is_list(body["ideas"])

      for idea <- body["ideas"] do
        assert %{"give" => _, "get" => _} = idea["market"]
        assert %{"mine" => _, "theirs" => _} = idea["season"]

        band =
          Application.fetch_env!(:sleeper_player_api, SleeperPlayerApi.Intel.TradeSearch)[
            :fair_band
          ]

        assert abs(idea["market"]["gapPct"]) <= band + 1.0e-9
        assert idea["market"]["moreEvenThan"] >= 0 and idea["market"]["moreEvenThan"] <= 1
      end
    end

    test "takes every mode, and refuses one it does not know", %{conn: conn} do
      for mode <- ~w(window win_now market) do
        body =
          build_conn()
          |> get(~p"/api/v1/leagues/#{@league}/trade-ideas?user_id=u1&mode=#{mode}")
          |> json_response(200)

        assert body["mode"] == mode
      end

      conn
      |> get(~p"/api/v1/leagues/#{@league}/trade-ideas?user_id=u1&mode=vibes")
      |> json_response(422)
    end

    test "is a 404 for a manager not in the league and a 422 without one", %{conn: conn} do
      conn |> get(~p"/api/v1/leagues/#{@league}/trade-ideas?user_id=nobody") |> json_response(404)
      build_conn() |> get(~p"/api/v1/leagues/#{@league}/trade-ideas") |> json_response(422)
    end
  end

  test "leaves picks out, and says so, when traded picks cannot be read", %{
    conn: conn,
    sleeper: sleeper,
    projections: projections
  } do
    seed_players()
    seed_values(["keeptradecut:sf", "fantasycalc"])
    stub_sleeper(sleeper, traded_picks: {500, %{}})
    stub_projections(projections)

    body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

    assert [%{"id" => "picks"}] = body["missing"]
    assert Enum.all?(body["teams"], &(&1["netPickValue"] == nil))
    assert Enum.all?(body["teams"], &(&1["futureDetail"]["picks"] == []))
  end

  test "ranks without FantasyCalc when its fetch fails", %{
    conn: conn,
    sleeper: sleeper,
    projections: projections,
    fantasy_calc: fantasy_calc
  } do
    # A 10-team league is not the stored slice, so FantasyCalc is fetched live.
    seed_players()
    seed_values(["keeptradecut:sf"])
    stub_sleeper(sleeper, league: league(%{"total_rosters" => 10}))
    stub_projections(projections)
    Bypass.stub(fantasy_calc, "GET", "/values/current", &Plug.Conn.resp(&1, 500, "down"))

    body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

    assert [%{"id" => "fc", "reason" => "FantasyCalc fetch failed: " <> _}] = body["missing"]
    assert Enum.map(body["sources"], & &1["id"]) == ~w(ktc projections)
    refute Map.has_key?(team(body, 1)["now"], "fc")
  end

  test "an inactive player is not started, as the app's player list omits him", %{
    conn: conn,
    sleeper: sleeper,
    projections: projections
  } do
    for {roster, players} <- @teams, {pos, id} <- players do
      seed_player(id, pos, active: not (roster == 1 and pos == "QB"))
    end

    seed_values(["keeptradecut:sf", "fantasycalc"])
    stub_sleeper(sleeper)
    stub_projections(projections)

    body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(200)

    started = team(body, 1)["lineups"]["ktc"]["starters"] |> Enum.map(& &1["playerId"])
    refute "101" in started
  end

  test "is a 503 with no KeepTradeCut values stored", %{
    conn: conn,
    sleeper: sleeper,
    projections: projections
  } do
    seed_players()
    stub_sleeper(sleeper)
    Bypass.stub(projections, "GET", "/projections/nfl/2026", &Plug.Conn.resp(&1, 200, "[]"))

    body = conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(503)

    assert body["errors"]["detail"] =~ "no dynasty values"
  end

  test "is a 404 for a league Sleeper does not know", %{conn: conn, sleeper: sleeper} do
    Bypass.stub(sleeper, "GET", "/league/#{@league}", &Plug.Conn.resp(&1, 404, "null"))

    conn |> get(~p"/api/v1/leagues/#{@league}/rankings") |> json_response(404)
  end
end
