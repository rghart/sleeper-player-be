import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :sleeper_player_api, SleeperPlayerApi.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "sleeper_player_api_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :sleeper_player_api, SleeperPlayerApiWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  https: [port: 4001],
  secret_key_base: "gBiZH1yu66CN0Xi010oZMYuRVQhpUExQHxrlie/mnbvdQ/4ZbNxG1zXFlWedmdSg",
  server: false

# Built at startup in production; in test the database is a sandbox that no
# test owns yet at that point.
config :sleeper_player_api, SleeperPlayerApiWeb.LegacyPlayersCache, warm_on_start: false

# In test we don't send emails.
config :sleeper_player_api, SleeperPlayerApi.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters.
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

config :cors_plug, origin: ~r/^localhost:[[:digit:]]+$/

if System.get_env("CI") do
  import_config "test.secret.exs"
end
