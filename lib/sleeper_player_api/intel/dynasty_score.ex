defmodule SleeperPlayerApi.Intel.DynastyScore do
  @moduledoc """
  A player's KeepTradeCut value, moved by the few stats that say something
  about where it goes next (docs/dynasty-engine.md, M6).

  The market price is the backbone, as in Late Round's Market Score: it is
  hard to beat, so a stat only earns a place by predicting a year's change in
  price better than the price alone, on seasons it was not fitted to. Of
  everything tried, these did:

    * **age** against what is typical at his price, everywhere;
    * **workload**, expected points a game (backs, receivers, tight ends);
    * **efficiency**, points a game past that workload from yards and catches
      (the same three);
    * **snap_trend**, his last five games' snap share against his season's
      (backs and receivers).

  Touchdown luck did not, at any position: the market already sees through it.
  For quarterbacks nothing but age past 32 did, so a quarterback is only ever
  moved down.

  Each factor is `effect * (his figure - what is typical at his price)`, in
  logs, and the sum is capped. `typical` is a curve in the price because a
  player worth 8,000 is expected to have a bigger workload than one worth
  3,000, and only the difference is news. Coefficients are in config, fitted
  by priv/calibration/dynasty_backtest.py on six seasons of expert dynasty
  ranks, because KTC's own history is shorter.

  Pure.
  """

  alias SleeperPlayerApi.Intel.UsageSignals

  # The fit's scoring: full PPR, whatever the league's. The figures have to
  # mean what they meant when the effects were measured.
  @ppr %{
    "pass_yd" => 0.04,
    "pass_td" => 4,
    "pass_int" => -2,
    "pass_2pt" => 2,
    "rush_yd" => 0.1,
    "rush_td" => 6,
    "rush_2pt" => 2,
    "rec" => 1,
    "rec_yd" => 0.1,
    "rec_td" => 6,
    "rec_2pt" => 2,
    "fum_lost" => -2
  }

  @recent 5

  @doc "The fit, its limits and how it tested, from config."
  def rules, do: Application.fetch_env!(:sleeper_player_api, __MODULE__) |> Map.new()

  @doc """
  One entry per player with a value, best score first.

  `values` is `%{player_id => ktc value}`, `player_info` is
  `Intel.lineup_players/1`'s output and `weeks` the season's stored weeks.
  A player worth less than `min_value`, with under `min_games` played, with no
  known age, or with nothing that counts for him (a quarterback under 32) keeps
  his KTC value: `basis` is then `"price"`, not `"stats"`.
  """
  @spec score(%{String.t() => number}, map, [map]) :: [map]
  def score(values, player_info, weeks) do
    rules = rules()

    figures =
      weeks
      |> UsageSignals.analyze(@ppr, 0)
      |> Map.new(&{&1.player_id, &1})

    scored =
      for {id, value} <- values, info = player_info[id], position = info["position"] do
        factors = factors(rules.fit[position], value, info["age"], figures[id], rules)
        moved = factors |> Enum.map(& &1.effect) |> Enum.sum() |> limit(position, rules)

        %{
          player_id: id,
          position: position,
          value: value,
          score: value * :math.exp(moved),
          change: :math.exp(moved) - 1,
          basis: if(factors == [], do: "price", else: "stats"),
          factors: Enum.map(factors, &%{&1 | effect: :math.exp(&1.effect) - 1})
        }
      end

    scored |> rank(:value, :value_rank) |> rank(:score, :score_rank)
  end

  defp factors(nil, _value, _age, _figures, _rules), do: []
  defp factors(_fit, _value, nil, _figures, _rules), do: []
  defp factors(_fit, _value, _age, nil, _rules), do: []

  defp factors(fit, value, age, figures, rules) do
    if value < rules.min_value or figures.season.games < rules.min_games do
      []
    else
      price = :math.log(value) - 8

      for {id, %{effect: effect, typical: {c0, c1, c2}} = factor} <- fit,
          figure = figure(id, age, figures, factor) do
        typical = c0 + c1 * price + c2 * price * price
        %{id: id, figure: figure, typical: typical, effect: effect * (figure - typical)}
      end
    end
  end

  # Sleeper gives whole years, so on average he is half a year past it.
  # Under `from`, his age is not a factor at all.
  defp figure("age", age, _figures, factor) do
    if age + 0.5 >= (factor[:from] || 0), do: age + 0.5
  end

  defp figure("workload", _age, figures, _factor), do: figures.season.expected

  defp figure("efficiency", _age, figures, _factor),
    do: figures.season.gap - figures.season.touchdown_points

  defp figure("snap_trend", _age, figures, _factor) do
    recent =
      figures.weeks |> Enum.take(-@recent) |> Enum.map(& &1.snap_share) |> Enum.reject(&is_nil/1)

    if recent != [], do: Enum.sum(recent) / length(recent) - figures.season.snap_share
  end

  defp limit(moved, position, rules),
    do: moved |> max(-rules.cap) |> min(if(position in rules.down_only, do: 0.0, else: rules.cap))

  defp rank(players, by, key) do
    players
    |> Enum.sort_by(&{-&1[by], &1.player_id})
    |> Enum.with_index(1)
    |> Enum.map(fn {player, rank} -> Map.put(player, key, rank) end)
  end
end
