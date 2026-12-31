defmodule SleeperPlayerApi.Intel.UsageSignalsTest do
  use ExUnit.Case, async: true

  alias SleeperPlayerApi.Intel.{NflverseCsv, UsageSignals}

  @ppr %{
    "rec" => 1.0,
    "rec_yd" => 0.1,
    "rush_yd" => 0.1,
    "rec_td" => 6.0,
    "rush_td" => 6.0,
    "fum_lost" => -2.0
  }

  # A week as points: `yards` and `touchdowns` he had, against what he should
  # have had.
  defp week(week, {yards, tds}, {expected_yards, expected_tds}, opts \\ []) do
    %{
      player_id: opts[:id] || "1",
      week: week,
      position: opts[:position] || "RB",
      team: "NYJ",
      opponent: "NE",
      actual: %{"rush_yd" => yards, "rush_td" => tds},
      expected: %{"rush_yd" => expected_yards, "rush_td" => expected_tds},
      target_share: nil,
      carry_share: 0.6,
      snap_share: opts[:snaps]
    }
  end

  defp only(weeks, through), do: weeks |> UsageSignals.analyze(@ppr, through) |> hd()

  test "flags real volume that has not paid off as a buy" do
    player = 1..4 |> Enum.map(&week(&1, {60, 0}, {80, 0.5})) |> only(4)

    assert player.flag == "buy"
    assert player.recent.points == 6.0
    assert player.recent.expected == 11.0
    assert player.recent.gap == -5.0
    assert player.recent.expected_touchdowns == 2.0
    # Three of the five points are touchdowns he was due.
    assert player.driver == "touchdowns"
  end

  test "flags points past the workload as a sell, and says when it is not touchdowns" do
    player = 1..4 |> Enum.map(&week(&1, {140, 0}, {90, 0})) |> only(4)

    assert player.flag == "sell"
    assert player.driver == "yards_and_catches"
  end

  test "a small workload is not a buy, however far short he falls" do
    assert (1..4 |> Enum.map(&week(&1, {10, 0}, {50, 0})) |> only(4)).flag == nil
  end

  test "reads only the last four games, and needs three" do
    cold = Enum.map(1..4, &week(&1, {60, 0}, {110, 0}))
    level = Enum.map(5..8, &week(&1, {110, 0}, {110, 0}))

    assert only(cold, 4).flag == "buy"
    assert only(cold ++ level, 8).flag == nil
    assert only(Enum.take(cold, 2), 2).flag == nil
  end

  test "reads the weeks in order, however they arrive" do
    cold = Enum.map(1..4, &week(&1, {60, 0}, {110, 0}))
    level = Enum.map(5..8, &week(&1, {110, 0}, {110, 0}))
    player = only(level ++ cold, 8)

    assert player.flag == nil
    assert Enum.map(player.weeks, & &1.week) == Enum.to_list(1..8)
  end

  test "says nothing about a player who has stopped playing" do
    cold = Enum.map(1..4, &week(&1, {60, 0}, {110, 0}))

    # A bye and a missed game is still current; three weeks out is not.
    assert only(cold, 6).flag == "buy"
    assert only(cold, 7).flag == nil
  end

  test "a quarterback needs more volume and a wider gap" do
    weeks = Enum.map(1..4, &week(&1, {60, 0}, {95, 0}, position: "QB"))
    assert only(weeks, 4).flag == nil
  end

  test "a role is growing or shrinking on snaps against his earlier games" do
    before = Enum.map(1..3, &week(&1, {50, 0}, {50, 0}, snaps: 0.40))
    now = fn snaps -> Enum.map(4..7, &week(&1, {50, 0}, {50, 0}, snaps: snaps)) end

    assert only(before ++ now.(0.60), 7).role == "growing"
    assert only(before ++ now.(0.20), 7).role == "shrinking"
    assert only(before ++ now.(0.45), 7).role == "steady"
    assert only(now.(0.60), 7).role == nil
  end

  test "Breece Hall on 2026-12-30: 6.2 points on a workload worth 14" do
    csv = File.read!("test/support/fixtures/nflverse/ep_weekly_2026.csv")
    {weeks, _} = NflverseCsv.player_weeks(csv, %{"00-0038120" => "8155"})
    hall = only(weeks, 16)

    assert hall.flag == "buy"
    assert_in_delta hall.recent.points, 6.2, 0.05
    assert_in_delta hall.recent.expected, 14.0, 0.3
  end
end
