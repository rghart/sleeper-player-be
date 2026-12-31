defmodule SleeperPlayerApi.Intel.NflverseCsvTest do
  use ExUnit.Case, async: true

  alias SleeperPlayerApi.Intel.NflverseCsv

  # Rows cut from the real files on 2026-12-30: five players' weeks 9-16, one
  # of the per-team rows with no player, and a snap-count row whose name has a
  # comma in it.
  @fixtures "test/support/fixtures/nflverse"
  @gsis %{"00-0038120" => "8155", "00-0039075" => "9493", "00-0037744" => "8130"}
  @pfr %{"HallBr03" => "8155"}

  defp file(name), do: File.read!(Path.join(@fixtures, name))

  defp week(rows, player_id, week),
    do: Enum.find(rows, &(&1.player_id == player_id and &1.week == week))

  test "keeps joined skill players, and counts the ones with no Sleeper id" do
    {rows, unmatched} = NflverseCsv.player_weeks(file("ep_weekly_2026.csv"), @gsis)

    assert rows |> Enum.map(& &1.player_id) |> Enum.uniq() |> Enum.sort() ==
             ["8130", "8155", "9493"]

    # Josh Allen's and Ted Hurst's weeks. The team row is not a player and is
    # not counted.
    assert unmatched == 15
  end

  test "stores a week's stats under Sleeper's scoring keys, expected beside actual" do
    snaps = NflverseCsv.snap_shares(file("snap_counts_2026.csv"), @pfr)
    {rows, _} = NflverseCsv.player_weeks(file("ep_weekly_2026.csv"), @gsis, snaps)
    hall = week(rows, "8155", 16)

    assert %{season: 2026, position: "RB", team: "NYJ", opponent: "NE", snap_share: 0.6} = hall
    assert hall.actual["rec"] == 2.0
    refute Map.has_key?(hall.actual, "rush_td")
    assert_in_delta hall.expected["rush_td"] + hall.expected["rec_td"], 0.88, 0.01
    # Nothing he did not do is stored.
    refute Map.has_key?(hall.actual, "pass_yd")
    assert hall.target_share > 0 and hall.target_share < 1
  end

  test "writes a tight end's catches under the premium's key as well" do
    {rows, _} = NflverseCsv.player_weeks(file("ep_weekly_2026.csv"), @gsis)
    mcbride = week(rows, "8130", 16)

    assert mcbride.actual["bonus_rec_te"] == mcbride.actual["rec"]
    assert mcbride.expected["bonus_rec_te"] == mcbride.expected["rec"]
  end

  test "spells the Rams the way Sleeper does, on either side" do
    {rows, _} = NflverseCsv.player_weeks(file("ep_weekly_2026.csv"), @gsis)

    assert week(rows, "9493", 9).team == "LAR"
    assert week(rows, "8130", 10).opponent == "LAR"
  end

  test "reads past a comma inside a quoted field" do
    csv = ~s(player,id,share\n"Bell, Jr.",B1,0.5\n"He said ""go""",B2,0.6\nPlain,B3,NA\n)

    assert csv |> NflverseCsv.rows(~w(id share missing)) |> Enum.to_list() == [
             %{"id" => "B1", "share" => "0.5"},
             %{"id" => "B2", "share" => "0.6"},
             %{"id" => "B3", "share" => "NA"}
           ]
  end

  test "a file with no rows is empty, not a crash" do
    assert Enum.to_list(NflverseCsv.rows("", ["a"])) == []
    assert NflverseCsv.player_weeks("season,week\n", %{}) == {[], 0}
  end
end
