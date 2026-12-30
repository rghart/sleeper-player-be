defmodule SleeperPlayerApi.Intel.DynastyScoreTest do
  # Reads the committed fit rather than one of its own: these are the numbers
  # the endpoint serves.
  use ExUnit.Case, async: true

  alias SleeperPlayerApi.Intel.DynastyScore

  # Eight level weeks: `yards` made on `expected` yards of workload, plus
  # touchdowns on none expected.
  defp weeks(id, position, yards, expected, opts \\ []) do
    for week <- 1..Keyword.get(opts, :games, 8) do
      %{
        player_id: id,
        week: week,
        position: position,
        team: "NYJ",
        opponent: "NE",
        actual: %{"rec_yd" => yards, "rec_td" => opts[:touchdowns] || 0},
        expected: %{"rec_yd" => expected},
        target_share: 0.2,
        carry_share: nil,
        snap_share: if(week > 3, do: opts[:late_snaps] || 0.8, else: 0.8)
      }
    end
  end

  defp score(position, age, value, weeks) do
    [player] =
      DynastyScore.score(
        %{"1" => value},
        %{"1" => %{"position" => position, "age" => age}},
        weeks
      )

    player
  end

  defp change(position, age, value, weeks), do: score(position, age, value, weeks).change

  test "a younger player at the same price and workload scores higher" do
    same = weeks("1", "WR", 120, 120)
    assert change("WR", 22, 5000, same) > change("WR", 28, 5000, same)
  end

  test "workload and yards past it raise a receiver, and touchdowns do not" do
    level = change("WR", 25, 5000, weeks("1", "WR", 120, 120))

    assert change("WR", 25, 5000, weeks("1", "WR", 160, 160)) > level
    assert change("WR", 25, 5000, weeks("1", "WR", 140, 120)) > level

    assert_in_delta change("WR", 25, 5000, weeks("1", "WR", 120, 120, touchdowns: 1)),
                    level,
                    1.0e-9
  end

  test "a shrinking role lowers a receiver" do
    assert change("WR", 25, 5000, weeks("1", "WR", 120, 120, late_snaps: 0.4)) <
             change("WR", 25, 5000, weeks("1", "WR", 120, 120))
  end

  test "the same workload is worth less to a player priced for more" do
    same = weeks("1", "WR", 120, 120)
    assert change("WR", 25, 8000, same) < change("WR", 25, 3000, same)
  end

  test "a quarterback is only ever moved down, and only for his age" do
    assert %{change: 0.0, basis: "price", factors: []} =
             score("QB", 30, 9000, weeks("1", "QB", 300, 200))

    assert change("QB", 37, 7000, weeks("1", "QB", 300, 200)) < -0.1
  end

  test "no score moves a value past the cap" do
    top = score("WR", 21, 5000, weeks("1", "WR", 400, 250))
    bottom = score("RB", 34, 5000, weeks("1", "RB", 0, 10))

    assert_in_delta top.score / 5000, :math.exp(0.35), 1.0e-9
    assert_in_delta bottom.score / 5000, :math.exp(-0.35), 1.0e-9
  end

  test "says what each factor was, what is typical at the price, and what it did" do
    player = score("TE", 24, 5000, weeks("1", "TE", 120, 120))

    assert player.basis == "stats"
    assert Enum.map(player.factors, & &1.id) == ~w(age workload efficiency)

    workload = Enum.find(player.factors, &(&1.id == "workload"))
    assert_in_delta workload.figure, 12.0, 1.0e-9
    assert_in_delta workload.typical, 11.75, 0.05
    assert workload.effect > 0

    product = player.factors |> Enum.map(&(1 + &1.effect)) |> Enum.product()
    assert_in_delta product, 1 + player.change, 1.0e-9
  end

  test "keeps KTC's value where there is too little to go on" do
    for {value, age, weeks} <- [
          {1000, 25, weeks("1", "WR", 120, 120)},
          {5000, nil, weeks("1", "WR", 120, 120)},
          {5000, 22, []},
          {5000, 22, weeks("1", "WR", 120, 120, games: 4)}
        ] do
      assert %{basis: "price", change: 0.0, factors: []} = player = score("WR", age, value, weeks)

      assert player.score == value
    end
  end

  test "ranks everyone both ways, best score first" do
    values = %{"1" => 5000, "2" => 5200, "3" => 900}

    info = %{
      "1" => %{"position" => "WR", "age" => 21},
      "2" => %{"position" => "WR", "age" => 31},
      "3" => %{"position" => "K", "age" => 30}
    }

    players =
      DynastyScore.score(values, info, weeks("1", "WR", 130, 120) ++ weeks("2", "WR", 130, 120))

    assert Enum.map(players, &{&1.player_id, &1.value_rank, &1.score_rank}) ==
             [{"1", 2, 1}, {"2", 1, 2}, {"3", 3, 3}]
  end
end
