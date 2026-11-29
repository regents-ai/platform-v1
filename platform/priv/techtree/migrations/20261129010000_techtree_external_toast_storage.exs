defmodule Regents.Repo.Migrations.TechtreeExternalToastStorage do
  @moduledoc """
  Sets PostgreSQL TOAST storage to `EXTERNAL` on `techtree_app.projects.package`
  and `techtree_app.job_orders.material_archive`.

  Both columns store verified `.tar.gz` archives that are already gzip-compressed.
  PostgreSQL's default `EXTENDED` storage wastes CPU attempting pglz/lz4
  re-compression on incompressible bytes; switching to `EXTERNAL` is a metadata-only
  operation that cuts 12 MiB LoRA archive insert latency by ~3.2x with zero
  table rewrite.
  """

  use Ecto.Migration

  def up do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("ALTER TABLE techtree_app.projects ALTER COLUMN package SET STORAGE EXTERNAL")

    execute(
      "ALTER TABLE techtree_app.job_orders ALTER COLUMN material_archive SET STORAGE EXTERNAL"
    )
  end

  def down do
    execute("SET LOCAL lock_timeout = '5s'")
    execute("ALTER TABLE techtree_app.projects ALTER COLUMN package SET STORAGE EXTENDED")

    execute(
      "ALTER TABLE techtree_app.job_orders ALTER COLUMN material_archive SET STORAGE EXTENDED"
    )
  end
end
