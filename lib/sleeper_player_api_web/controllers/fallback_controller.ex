defmodule SleeperPlayerApiWeb.FallbackController do
  @moduledoc """
  Translates controller action results into valid `Plug.Conn` responses.

  See `Phoenix.Controller.action_fallback/1` for more details.
  """
  use SleeperPlayerApiWeb, :controller

  # This clause is an example of how to handle resources that cannot be found.
  def call(conn, {:error, :not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(html: SleeperPlayerApiWeb.ErrorHTML, json: SleeperPlayerApiWeb.ErrorJSON)
    |> render(:"404")
  end

  # `AvailabilityController` (plan §3f step 4): the draft id in the URL
  # isn't in Sleeper at all (never crawled, and `/draft/:id` itself 404s).
  def call(conn, {:error, :draft_not_found}) do
    conn
    |> put_status(:not_found)
    |> put_view(html: SleeperPlayerApiWeb.ErrorHTML, json: SleeperPlayerApiWeb.ErrorJSON)
    |> render(:"404")
  end

  # A required query param is missing (`AvailabilityController` requires
  # `user_id`).
  def call(conn, {:error, {:missing_param, key}}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{errors: %{detail: "missing required param: #{key}"}})
  end

  # A query param that must be numeric wasn't (`AvailabilityController`'s
  # `at_pick`/`limit`). Previously these were parsed with
  # `String.to_integer/1`, which raises rather than returning an error, so
  # `?limit=abc` came back as a 500.
  def call(conn, {:error, {:invalid_param, key, value}}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{
      errors: %{detail: "#{key} must be an integer, got: #{inspect(value)}"}
    })
  end

  # A query param read as a number but is not one this API will accept
  # (`MarketSettings`' league-shape bounds). Separate from `:invalid_param`
  # for the same reason `:pick_out_of_range` is: telling someone `999` is not
  # an integer is a false statement about a perfectly good integer.
  def call(conn, {:error, {:param_out_of_range, key, value, min, max}}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{
      errors: %{detail: "#{key} must be between #{min} and #{max}, got: #{inspect(value)}"}
    })
  end

  # `at_pick` parsed as an integer but isn't a pick this draft has
  # (`SleeperPlayerApi.Intel.Availability.build/1`). The upper bound is
  # `last_pick + 1` because that is the `currentPick` a finished draft
  # reports — see the range check itself for why.
  def call(conn, {:error, {:pick_out_of_range, at_pick, last_pick}}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{
      errors: %{
        detail:
          "at_pick must be between 1 and #{last_pick + 1} for this #{last_pick}-pick draft, got: #{at_pick}"
      }
    })
  end

  # `SleeperPlayerApi.Intel.PickOwnership` couldn't resolve the draft's own
  # order (not `"linear"`/`"snake"`) — per `Availability`'s moduledoc, this
  # is a hard failure rather than a degraded response, because serving
  # survival numbers computed from unresolved pick ownership is the one
  # thing the plan says this feature must never do.
  def call(conn, {:error, {:unsupported_draft_type, type}}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{errors: %{detail: "unsupported draft type: #{type}"}})
  end

  # `PickOwnership.resolve_roster/5` couldn't find a roster for a draft
  # slot — Sleeper's `slot_to_roster_id` was missing or incomplete for this
  # draft. Same "hard failure, never a fabricated board" reasoning as
  # `:unsupported_draft_type` above.
  def call(conn, {:error, {:unmapped_slot, slot}}) do
    conn
    |> put_status(:unprocessable_entity)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{errors: %{detail: "no roster mapped for draft slot #{slot}"}})
  end

  # The asking manager holds no roster in the league
  # (`TradeController.index/2`). A 404 rather than an empty list, because
  # "you are not in this league" and "no trades were found" are different
  # answers and rendering them the same would have someone conclude their
  # league is quiet when they are looking at the wrong league.
  def call(conn, {:error, {:not_in_league, user_id}}) do
    conn
    |> put_status(:not_found)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{
      errors: %{detail: "no roster in this league for user #{user_id}"}
    })
  end

  # Sleeper answered, but not with the shape this endpoint needs. Distinct
  # from a transport failure: retrying will not help, and it is the signal
  # that their API changed under us.
  # `LeagueRankingController`: no KeepTradeCut values are stored, so there
  # is no Future score and no ranking. Not a 502 - nothing upstream failed in
  # this request - but a state the hourly refresh fixes, hence "unavailable".
  def call(conn, {:error, :no_dynasty_values}) do
    conn
    |> put_status(:service_unavailable)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{
      errors: %{detail: "no dynasty values are stored yet, so the league cannot be ranked"}
    })
  end

  # `LeagueSignalController`: no weekly usage is stored and none could be
  # fetched. Unavailable for the same reason as above: the nightly job fixes it.
  def call(conn, {:error, :no_usage}) do
    conn
    |> put_status(:service_unavailable)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{errors: %{detail: "no weekly usage is stored yet"}})
  end

  def call(conn, {:error, {:upstream_shape, path}}) do
    conn
    |> put_status(:bad_gateway)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{
      errors: %{detail: "unexpected response shape from Sleeper for #{path}"}
    })
  end

  # Anything else an action returns as `{:error, reason}` — e.g. the
  # `/league/:id/rosters` fetch in `Intel.availability/2` failing.
  def call(conn, {:error, reason}) do
    conn
    |> put_status(:bad_gateway)
    |> put_view(json: SleeperPlayerApiWeb.ErrorJSON)
    |> Phoenix.Controller.json(%{errors: %{detail: inspect(reason)}})
  end
end
