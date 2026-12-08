#' A function to extract the edges from a parquet database containing the nodes
#'
#' @param nodes Path to the nodes parquet dataset
#' @param output output folder, in which the parquet database containing the
#'   edges called `edges` will be savedp default: temporary directory.
#' @param duckdb_config DuckDB settings for the edge-extraction connection.
#'   See [snowball_duckdb_config()].
#' @param verbose Logical indicating whether to show a verbose information.
#'   Defaults to `FALSE`
#'
#' @return A list containing 2 elements:
#' - nodes: dataframe with publication records.
#' The last column `oa_input` indicates whether the work was one of the input
#'   `identifier`(s).
#' - edges: publication link dataframe of 2 columns `from, to`
#' such that a row `A, B` means A -> B means A cites B. In bibliometrics, the
#'   "citation action" comes from A to B.
#'
#' @export
#'
#' @importFrom duckdb duckdb duckdb_register_arrow
#' @importFrom DBI dbConnect dbDisconnect dbExecute
#' @importFrom arrow write_parquet
#'
#' @md
#'
#' @examples
#' \dontrun{
#'
#' snowball_docs <- pro_snowball(
#'    identifier = c("W2741809807", "W2755950973"),
#'    citing_params = list(from_publication_date = "2022-01-01"),
#'    cited_by_params = list(),
#'    verbose = TRUE
#' )
#'
#' # Identical to above, but searches using paper DOIs
#'
#' snowball_docs_doi <- oa_snowball(
#'    doi = c("10.1016/j.joi.2017.08.007", "10.7717/peerj.4375"),
#'    citing_params = list(from_publication_date = "2022-01-01"),
#'    cited_by_params = list(),
#'    verbose = TRUE
#' )
#' }
pro_snowball_extract_edges <- function(
  nodes = NULL,
  output = tempfile(fileext = ".snowball"),
  duckdb_config = NULL,
  verbose = FALSE
) {
  output <- normalizePath(output, mustWork = FALSE)
  cfg <- .osb_resolve_duckdb_config(duckdb_config)

  edges <- file.path(output, "edges")

  if (file.exists(edges)) {
    if (verbose) {
      message(
        "Deleting and recreating `",
        edges,
        "` to avoid inconsistencies."
      )
    }
    unlink(edges, recursive = TRUE)
    dir.create(edges, recursive = TRUE)
  }

  # Extract Edges -------------------------------------------------

  duck <- .osb_con(cfg, tag = "edges", output = output)
  con <- duck$con

  on.exit({
    try(DBI::dbDisconnect(con, shutdown = TRUE), silent = TRUE)
    if (!is.null(duck$temp_dir)) {
      unlink(duck$temp_dir, recursive = TRUE, force = TRUE)
    }
  })

  # A native parquet view, not duckdb_register_arrow(). extract_edges.sql
  # scans `nodes` six times (edges_basic, keypaper, and four joins); through
  # the Arrow bridge DuckDB cannot push projections into those scans, so a
  # ~51-column node set with nested structs was pulled across it repeatedly.
  # read_parquet gives real projection pushdown and spill-aware joins.
  DBI::dbExecute(
    con,
    sprintf(
      "CREATE OR REPLACE VIEW nodes AS
       SELECT * FROM read_parquet('%s/**/*.parquet', hive_partitioning = true)",
      nodes
    )
  )

  DBI::dbExecute(con, .osb_id_key_macro)
  sql_text <- system.file("extract_edges.sql", package = "openalexSnowball") |>
    readLines() |>
    paste(collapse = "\n")
  DBI::dbExecute(conn = con, statement = sql_text)

  # Create edges ---------------------------------------------------

  # No outer DISTINCT: `edges` is built on edges_basic, which already applies
  # SELECT DISTINCT, and edge_type is functionally determined by (from, to).
  # The extra hash aggregate over the whole exploded edge set bought nothing.
  paste0(
    "COPY ( ",
    "   SELECT ",
    "       * ",
    "   FROM ",
    "       edges",
    ") TO '",
    edges,
    "' ",
    "(FORMAT PARQUET, COMPRESSION SNAPPY, PARTITION_BY (edge_type))"
  ) |>
    DBI::dbExecute(conn = con)

  # Return path to snowball ------------------------------------------------

  return(normalizePath(output))
}
