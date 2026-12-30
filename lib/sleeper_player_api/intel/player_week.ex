defmodule SleeperPlayerApi.Intel.PlayerWeek do
  @moduledoc """
  One player's regular-season week, as stored by
  `SleeperPlayerApi.Tasks.RefreshWeeklyUsage`. See the migration for why the
  stats are kept under Sleeper's scoring keys rather than as points.
  """

  use Ecto.Schema

  @primary_key false
  schema "player_weeks" do
    field :season, :integer
    field :week, :integer
    field :player_id, :string
    field :position, :string
    field :team, :string
    field :opponent, :string
    field :actual, :map
    field :expected, :map
    field :target_share, :float
    field :carry_share, :float
    field :snap_share, :float

    timestamps()
  end
end
