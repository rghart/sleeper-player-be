defmodule SleeperPlayerApi.Tasks.RefreshWeeklyUsageTest do
  # Points four clients at Bypass through shared Application env.
  use SleeperPlayerApi.DataCase, async: false

  alias SleeperPlayerApi.Intel.WeeklyUsage
  alias SleeperPlayerApi.Tasks.RefreshWeeklyUsage

  @fixtures "test/support/fixtures/nflverse"

  setup do
    bypass = Bypass.open()
    base = "http://localhost:#{bypass.port}"

    env = [
      sleeper_base_url: base,
      ffopportunity_base_url: base <> "/ep",
      nflverse_base_url: base <> "/nfl",
      player_id_crosswalk_url: base <> "/db_playerids.csv"
    ]

    for {key, value} <- env, do: Application.put_env(:sleeper_player_api, key, value)
    on_exit(fn -> for {key, _} <- env, do: Application.delete_env(:sleeper_player_api, key) end)

    stub(bypass, "/state/nfl", 200, ~s({"season":"2026"}))
    stub(bypass, "/db_playerids.csv", 200, file("db_playerids.csv"))
    {:ok, bypass: bypass}
  end

  defp file(name), do: File.read!(Path.join(@fixtures, name))

  defp stub(bypass, path, status, body),
    do: Bypass.stub(bypass, "GET", path, &Plug.Conn.resp(&1, status, body))

  defp stub_season(bypass, season, status \\ 200) do
    stub(bypass, "/ep/ep_weekly_#{season}.csv", status, file("ep_weekly_2026.csv"))

    stub(
      bypass,
      "/nfl/snap_counts/snap_counts_#{season}.csv",
      status,
      file("snap_counts_2026.csv")
    )
  end

  test "stores the season, and a second run replaces it rather than doubling it", %{
    bypass: bypass
  } do
    stub_season(bypass, 2026)

    assert {:ok, %{rows: 30, unmatched: 0}} = RefreshWeeklyUsage.refresh()
    assert {:ok, %{rows: 30}} = RefreshWeeklyUsage.refresh()

    assert WeeklyUsage.latest_season() == 2026
    assert {16, %DateTime{}} = WeeklyUsage.coverage(2026)

    weeks = WeeklyUsage.weeks(2026, ["8155"])
    assert Enum.map(weeks, & &1.week) == [9, 10, 11, 12, 14, 15, 16]
    assert %{team: "NYJ", opponent: "NE", snap_share: 0.6} = List.last(weeks)
    assert List.last(weeks).actual["rec"] == 2.0
  end

  test "goes on without snap counts", %{bypass: bypass} do
    stub_season(bypass, 2026)
    stub(bypass, "/nfl/snap_counts/snap_counts_2026.csv", 500, "")

    assert {:ok, %{rows: 30}} = RefreshWeeklyUsage.refresh(2026)
    assert Enum.all?(WeeklyUsage.weeks(2026), &(&1.snap_share == nil))
  end

  test "a failed or empty fetch keeps what was stored", %{bypass: bypass} do
    stub_season(bypass, 2026)
    RefreshWeeklyUsage.refresh(2026)

    stub_season(bypass, 2026, 503)
    assert {:error, {:http_error, 503}} = RefreshWeeklyUsage.refresh(2026)

    stub(bypass, "/ep/ep_weekly_2026.csv", 200, "season,week\n")
    assert {:error, {:empty, 0}} = RefreshWeeklyUsage.refresh(2026)

    assert length(WeeklyUsage.weeks(2026)) == 30
  end

  test "ensure/0 falls back to last season before this one has games", %{bypass: bypass} do
    stub_season(bypass, 2026, 404)
    # The fixture's rows all say 2026, so read it as last year's file.
    last_year = file("ep_weekly_2026.csv") |> String.replace("\n2026,", "\n2025,")
    stub_season(bypass, 2025)
    stub(bypass, "/ep/ep_weekly_2025.csv", 200, last_year)

    assert RefreshWeeklyUsage.ensure() == 2025
    assert RefreshWeeklyUsage.ensure() == 2025
    assert length(WeeklyUsage.weeks(2025)) == 30
  end

  test "ensure/0 is nil when there is nothing to fetch", %{bypass: bypass} do
    stub_season(bypass, 2026, 404)
    stub_season(bypass, 2025, 404)
    assert RefreshWeeklyUsage.ensure() == nil
  end
end
