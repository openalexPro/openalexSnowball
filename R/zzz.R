.onLoad <- function(libname, pkgname) {
  openalexEcosystemCore::eco_register(
    "openalexSnowball",
    duckdb_config = openalexEcosystemCore::eco_setting(
      NULL,
      .osb_is_duckdb_config,
      "DuckDB settings (fields of snowball_duckdb_config()) used by default"
    )
  )
}
