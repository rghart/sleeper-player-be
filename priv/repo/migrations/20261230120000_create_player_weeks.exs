defmodule SleeperPlayerApi.Repo.Migrations.CreatePlayerWeeks do
  use Ecto.Migration

  # One row per player per regular-season week: what he did, what his workload
  # was worth, and how much of his team's offence he was (docs/dynasty-engine.md,
  # M6). From nflverse, about 5,000 rows and 3MB a season.
  #
  # `actual` and `expected` are stat maps under Sleeper's own scoring keys
  # (`rec_yd`, `rush_td`, ...), not fantasy points, for the same reason
  # `player_projections.stats` is: each league scores the row against its own
  # `scoring_settings`.
  def change do
    create table(:player_weeks, primary_key: false) do
      add :season, :integer, null: false
      add :week, :integer, null: false
      add :player_id, :string, null: false
      add :position, :string, null: false
      add :team, :string, null: false
      add :opponent, :string, null: false
      add :actual, :map, null: false, default: %{}
      add :expected, :map, null: false, default: %{}
      add :target_share, :float
      add :carry_share, :float
      add :snap_share, :float

      timestamps()
    end

    create unique_index(:player_weeks, [:season, :week, :player_id])
  end
end
