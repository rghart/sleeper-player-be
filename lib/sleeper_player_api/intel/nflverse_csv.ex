defmodule SleeperPlayerApi.Intel.NflverseCsv do
  @moduledoc """
  Reads nflverse's CSV files into the rows this app stores. Pure.

  The expected-points file has about 160 columns and 5,000 rows, and the VM has
  under 1GB of memory, so rows are read one at a time and only the named
  columns are kept. Strings that outlive the read are copied, because a slice
  of the file would otherwise keep all 4.5MB of it alive.
  """

  @positions ~w(QB RB WR TE)

  # nflverse's team code => Sleeper's, where they differ.
  @teams %{"LA" => "LAR"}

  # Sleeper's scoring key => ffopportunity's column. The expected value is the
  # same column with `_exp` on the end.
  @stats [
    {"pass_yd", "pass_yards_gained"},
    {"pass_td", "pass_touchdown"},
    {"pass_int", "pass_interception"},
    {"pass_2pt", "pass_two_point_conv"},
    {"pass_fd", "pass_first_down"},
    {"rush_yd", "rush_yards_gained"},
    {"rush_td", "rush_touchdown"},
    {"rush_2pt", "rush_two_point_conv"},
    {"rush_fd", "rush_first_down"},
    {"rec", "receptions"},
    {"rec_yd", "rec_yards_gained"},
    {"rec_td", "rec_touchdown"},
    {"rec_2pt", "rec_two_point_conv"},
    {"rec_fd", "rec_first_down"}
  ]

  @doc """
  Every row of a CSV as `%{column => string}`, for the columns named. A column
  the file does not have is left out of the maps.

  Quoted fields are handled, because the snap-count file has names with commas
  in them ahead of the id it is joined on.
  """
  @spec rows(String.t(), [String.t()]) :: Enumerable.t()
  def rows(csv, columns) do
    case String.split(csv, ["\r\n", "\n"], parts: 2) do
      [header, body] ->
        wanted =
          for {name, index} <- header |> split_line() |> Enum.with_index(),
              name in columns,
              into: %{},
              do: {index, name}

        body
        |> String.split(["\r\n", "\n"], trim: true)
        |> Stream.map(fn line ->
          for {value, index} <- line |> split_line() |> Enum.with_index(),
              name = wanted[index],
              into: %{},
              do: {name, value}
        end)

      _ ->
        []
    end
  end

  defp split_line(line) do
    if String.contains?(line, "\""),
      do: split_quoted(line, "", [], false),
      else: String.split(line, ",")
  end

  defp split_quoted("", field, done, _quoted), do: Enum.reverse([field | done])

  defp split_quoted("\"\"" <> rest, field, done, true),
    do: split_quoted(rest, field <> "\"", done, true)

  defp split_quoted("\"" <> rest, field, done, quoted),
    do: split_quoted(rest, field, done, not quoted)

  defp split_quoted("," <> rest, field, done, false),
    do: split_quoted(rest, "", [field | done], false)

  defp split_quoted(<<char::utf8, rest::binary>>, field, done, quoted),
    do: split_quoted(rest, field <> <<char::utf8>>, done, quoted)

  @doc """
  The expected-points file as storable rows, plus how many player-weeks had no
  Sleeper id: `{rows, unmatched}`.

  `ids` is `%{gsis_id => sleeper_id}` and `snaps` is `snap_shares/2`'s output.
  Rows for positions no lineup starts, and the per-team rows with no player,
  are skipped without being counted.
  """
  @spec player_weeks(String.t(), %{String.t() => String.t()}, map) :: {[map], non_neg_integer}
  def player_weeks(csv, ids, snaps \\ %{}) do
    csv
    |> rows(columns())
    |> Enum.reduce({[], 0}, fn row, {rows, unmatched} ->
      cond do
        row["position"] not in @positions -> {rows, unmatched}
        ids[row["player_id"]] == nil -> {rows, unmatched + 1}
        true -> {[player_week(row, ids[row["player_id"]], snaps) | rows], unmatched}
      end
    end)
    |> then(fn {rows, unmatched} -> {Enum.reverse(rows), unmatched} end)
  end

  defp columns do
    ~w(season week game_id player_id position posteam rec_attempt rush_attempt
       rec_attempt_team rush_attempt_team rec_fumble_lost rush_fumble_lost) ++
      Enum.flat_map(@stats, fn {_key, column} -> [column, column <> "_exp"] end)
  end

  defp player_week(row, sleeper_id, snaps) do
    week = integer(row["week"])

    %{
      season: integer(row["season"]),
      week: week,
      player_id: :binary.copy(sleeper_id),
      position: :binary.copy(row["position"]),
      team: team(row["posteam"]),
      opponent: opponent(row["game_id"], row["posteam"]),
      actual: row |> stats("", row["position"]) |> with_fumbles(row),
      expected: stats(row, "_exp", row["position"]),
      target_share: share(row["rec_attempt"], row["rec_attempt_team"]),
      carry_share: share(row["rush_attempt"], row["rush_attempt_team"]),
      snap_share: snaps[{week, sleeper_id}]
    }
  end

  # Zeroes are left out: a running back has no passing line to store. A tight
  # end's catches are written twice, the second under the premium's own key, so
  # a TE-premium league scores the row the way Sleeper does.
  defp stats(row, suffix, position) do
    stats =
      for {key, column} <- @stats,
          value = number(row[column <> suffix]),
          value != 0,
          into: %{},
          do: {key, value}

    case {position, stats["rec"]} do
      {_, nil} -> stats
      {position, rec} -> Map.put(stats, "bonus_rec_" <> String.downcase(position), rec)
    end
  end

  # Lost fumbles count against what he scored, as they do on Sleeper. Nobody
  # is expected to lose one, so they are all bad luck here.
  defp with_fumbles(stats, row) do
    case number(row["rec_fumble_lost"]) + number(row["rush_fumble_lost"]) do
      lost when lost > 0 -> Map.put(stats, "fum_lost", lost)
      _ -> stats
    end
  end

  # `2026_01_ATL_PIT`: the team that is not his.
  defp opponent(game_id, team) do
    case String.split(game_id || "", "_") do
      [_season, _week, away, home] -> team(if(away == team, do: home, else: away))
      _ -> ""
    end
  end

  @doc "A team code as Sleeper writes it."
  @spec team(String.t() | nil) :: String.t()
  def team(nil), do: ""
  def team(code), do: @teams[code] || :binary.copy(code)

  @doc """
  The snap-count file as `%{{week, sleeper_id} => share}`, the share of his
  offence's snaps he was on the field for, 0 to 1. `ids` is
  `%{pfr_id => sleeper_id}`. Regular season only.
  """
  @spec snap_shares(String.t(), %{String.t() => String.t()}) :: map
  def snap_shares(csv, ids) do
    csv
    |> rows(~w(week game_type pfr_player_id offense_pct))
    |> Enum.reduce(%{}, fn row, shares ->
      id = ids[row["pfr_player_id"]]

      if id && row["game_type"] == "REG",
        do: Map.put(shares, {integer(row["week"]), id}, number(row["offense_pct"])),
        else: shares
    end)
  end

  defp share(part, whole) do
    whole = number(whole)
    if whole > 0, do: number(part) / whole
  end

  defp integer(text), do: trunc(number(text))

  # nflverse writes a missing number as an empty field or `NA`.
  defp number(nil), do: 0

  defp number(text) do
    case Float.parse(text) do
      {value, ""} -> value
      _ -> 0
    end
  end
end
