defmodule SleeperPlayerApi.Intel.MatchupsTest do
  use ExUnit.Case, async: true

  alias SleeperPlayerApi.Intel.Matchups

  @scoring %{"rush_yd" => 0.1}

  defp back(week, team, opponent, points) do
    %{
      week: week,
      player_id: "#{team}-rb",
      position: "RB",
      team: team,
      opponent: opponent,
      actual: %{"rush_yd" => points * 10}
    }
  end

  defp rating(defenses, team, position \\ "RB"),
    do: Enum.find(defenses, &(&1.team == team)).ratings[position]

  # GOOD's backs always score 30 and BAD's 10, whoever they play. SOFT and
  # HARD have each allowed only what those offenses always get, but SOFT drew
  # GOOD three times and HARD drew BAD three times.
  defp schedule_only do
    for week <- 1..4,
        {team, points} <- [{"GOOD", 30}, {"BAD", 10}] do
      soft_turn = if team == "GOOD", do: week < 4, else: week == 4
      back(week, team, if(soft_turn, do: "SOFT", else: "HARD"), points)
    end
  end

  test "most of what a schedule did to a defense is taken back out" do
    defenses = Matchups.rate(schedule_only(), @scoring)
    soft = rating(defenses, "SOFT")
    hard = rating(defenses, "HARD")

    assert soft.allowed == 25.0
    assert hard.allowed == 15.0
    # 10 points apart as allowed, and under 2 as rated.
    assert soft.adjusted - hard.adjusted < 2
  end

  test "a defense that changes what every offense gets is rated for it" do
    weeks =
      for week <- 1..12, team <- ["A", "B"] do
        leaky = rem(week, 2) == if(team == "A", do: 0, else: 1)
        back(week, team, if(leaky, do: "LEAKY", else: "TIGHT"), if(leaky, do: 26, else: 14))
      end

    defenses = Matchups.rate(weeks, @scoring)

    assert %{rank: 1, average: 20.0} = leaky = rating(defenses, "LEAKY")
    # 6 over average in 12 games, pulled towards zero by 16 more.
    assert_in_delta leaky.adjusted, 6 * 12 / 28, 0.01
    assert rating(defenses, "TIGHT").rank == 2
    assert_in_delta rating(defenses, "TIGHT").adjusted, -leaky.adjusted, 0.01
  end

  test "a position held to nothing counts as zero, not as missing" do
    defenses = Matchups.rate(schedule_only(), @scoring)

    assert %{allowed: 0.0, adjusted: 0.0} = rating(defenses, "SOFT", "TE")
    assert Enum.find(defenses, &(&1.team == "SOFT")).games == 4
  end

  test "no weeks, no ratings" do
    assert Matchups.rate([], @scoring) == []
  end

  test "upcoming lists each side's unplayed games, soonest first" do
    game = fn week, home, away, status ->
      %{"week" => week, "home" => home, "away" => away, "status" => status}
    end

    assert Matchups.upcoming([
             game.(18, "DAL", "NYG", "pre_game"),
             game.(17, "PHI", "DAL", "pre_game"),
             game.(16, "DAL", "WAS", "complete")
           ]) == %{
             "DAL" => [
               %{week: 17, opponent: "PHI", home: false},
               %{week: 18, opponent: "NYG", home: true}
             ],
             "NYG" => [%{week: 18, opponent: "DAL", home: false}],
             "PHI" => [%{week: 17, opponent: "DAL", home: true}]
           }
  end
end
