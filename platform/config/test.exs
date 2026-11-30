import Config

config :regents, RegentsWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "test-only-secret-key-base-0123456789abcdefghijklmnopqrstuvwxyzAB",
  server: false

config :phoenix, :plug_init_mode, :runtime
