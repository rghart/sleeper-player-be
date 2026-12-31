defmodule SleeperPlayerApi.Intel.WeeklyUsage do
  @moduledoc """
  Reads and writes `player_weeks`: the stored nflverse weeks behind the usage
  signals (docs/dynasty-engine.md, M6). The only place that touches the table.
  """

  import Ecto.Query

  alias SleeperPlayerApi.Intel.PlayerWeek
  alias SleeperPlayerApi.Repo

  # Postgres takes 65,535 parameters a statement; a row is 13.
  @batch_size 1_000

  @doc """
  Replaces `season`'s stored weeks with `rows` (`NflverseCsv.player_weeks/3`'s
  output), in one transaction. The whole season is replaced because nflverse
  republishes it whole, corrections included. Returns the number stored.
  """
  @spec replace(integer, [map]) :: {:ok, non_neg_integer} | {:error, term}
  def replace(season, rows) do
    now = NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second)

    Repo.transaction(fn ->
      Repo.delete_all(from(w in PlayerWeek, where: w.season == ^season))

      rows
      |> Stream.map(&Map.merge(&1, %{inserted_at: now, updated_at: now}))
      |> Stream.chunk_every(@batch_size)
      |> Enum.reduce(0, fn chunk, count ->
        {n, _} = Repo.insert_all(PlayerWeek, chunk)
        count + n
      end)
    end)
  end

  @doc "The latest season with weeks stored, or nil."
  @spec latest_season() :: integer | nil
  def latest_season, do: Repo.one(from(w in PlayerWeek, select: max(w.season)))

  @doc """
  `season`'s stored weeks as plain maps, oldest first. Pass `player_ids` to
  read only those players.
  """
  @spec weeks(integer, [String.t()] | :all) :: [map]
  def weeks(season, player_ids \\ :all) do
    query =
      from(w in PlayerWeek,
        where: w.season == ^season,
        order_by: [w.week, w.player_id],
        select:
          map(w, [
            :week,
            :player_id,
            :position,
            :team,
            :opponent,
            :actual,
            :expected,
            :target_share,
            :carry_share,
            :snap_share
          ])
      )

    case player_ids do
      :all -> query
      ids -> where(query, [w], w.player_id in ^ids)
    end
    |> Repo.all()
  end

  @doc "The last week stored for `season`, and when it was stored: `{week, datetime}`, or nil."
  @spec coverage(integer) :: {integer, DateTime.t()} | nil
  def coverage(season) do
    case Repo.one(
           from(w in PlayerWeek,
             where: w.season == ^season,
             select: {max(w.week), max(w.updated_at)}
           )
         ) do
      {nil, _} -> nil
      {week, stored_at} -> {week, DateTime.from_naive!(stored_at, "Etc/UTC")}
    end
  end
end
