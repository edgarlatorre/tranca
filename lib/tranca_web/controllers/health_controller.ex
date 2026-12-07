defmodule TrancaWeb.HealthController do
  @moduledoc """
  `GET /health` for the Kubernetes probes: 200 while the app can serve
  requests. Excluded from `force_ssl` (see `config/prod.exs`), because the
  probes use plain HTTP without `X-Forwarded-Proto`.
  """

  use TrancaWeb, :controller

  def show(conn, _params), do: text(conn, "ok")
end
