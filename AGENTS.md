# ExWebull

Elixir client for the [Webull OpenAPI](https://developer.webull.com/apis/docs/),
current `x-version: v2` surface:

- **Trading** — unified place/preview/replace/cancel and batch place across
  equities, options, futures, crypto, and event contracts; order history and
  settlement activity.
- **Accounts** — account list, balances, option-aware positions.
- **Instruments** — stock, option contract, futures, crypto, and event contracts.

Uses Req + Jason (plus decimal, MQTT/gRPC bits where the API needs them).
README has installation and endpoint coverage.


## Conventions

- HTTP with `Req`, JSON with `Jason`. Return `{:ok, value}` or `{:error, reason}`.
- Tests must not hit the network: use `Req.Test` or `Mimic` stubs already in the suite.
- Do not add dependencies unless asked. Keep the public API stable.
- Run `mix test` and `mix format --check-formatted` before committing.

