# Offline snowball: pro_snowball(snapshot = ...).
#
# No network and no VCR cassettes -- the whole point is that this path never
# touches the API.

test_that("snapshot mode produces the same construct as the API path", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )

  expect_equal(res, normalizePath(out))
  # nodes/, edges/ and the provenance sidecar; all intermediates cleaned up
  expect_setequal(
    list.files(res),
    # `_snowball_run.parquet` is the resume manifest; `.osb_done/` is hidden.
    c("nodes", "edges", "snowball_meta.parquet", "_snowball_run.parquet")
  )

  # A relation partition may legitimately be absent once nodes are
  # deduplicated: if everything the keypapers cite is itself a keypaper or a
  # citer, those rows are promoted and `relation=cited` is never written.
  # DuckDB does not write empty partitions.
  expect_identical(
    list.files(file.path(res, "nodes"), pattern = "^[^_]"),
    "query=snowball"
  )
  expect_true(file.exists(
    file.path(res, "nodes", "query=snowball", "_query.json")
  ))
  parts <- list.files(
    file.path(res, "nodes", "query=snowball"),
    pattern = "^[^_]"
  )
  expect_true(all(
    parts %in% c("relation=keypaper", "relation=citing", "relation=cited")
  ))
  expect_true("relation=keypaper" %in% parts)
  expect_true(all(
    list.files(file.path(res, "edges")) %in%
      c("edge_type=core", "edge_type=extended", "edge_type=outside")
  ))
})

test_that("read_snowball() reads the offline construct unmodified", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )

  sb <- read_snowball(res, return_data = TRUE, shorten_ids = TRUE)
  expect_named(sb, c("nodes", "edges"))
  expect_equal(sort(names(sb$edges)), c("edge_type", "from", "to"))
  expect_gt(nrow(sb$nodes), 0L)

  # snowball_oa_input is BOOLEAN after assembly, TRUE for exactly the keypapers
  expect_type(sb$nodes$snowball_oa_input, "logical")
  expect_setequal(sb$nodes$id[sb$nodes$snowball_oa_input], f$ids[c(1, 4)])

  # every edge_type filter combination works
  for (et in list("core", "extended", "outside", c("core", "extended"))) {
    expect_no_error(read_snowball(res, return_data = TRUE, edge_type = et))
  }
})

test_that("the three edge_type classes are mutually exclusive", {
  # The implementation in inst/extract_edges.sql makes them exclusive, while
  # ?read_snowball describes extended as a superset of core. This test pins the
  # actual behaviour so a future fix to either fails loudly rather than
  # changing semantics silently.
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )

  n <- function(et) {
    nrow(read_snowball(res, return_data = TRUE, edge_type = et)$edges)
  }
  expect_equal(n("core") + n("extended"), n(c("core", "extended")))
  expect_equal(
    n("core") + n("extended") + n("outside"),
    n(c("core", "extended", "outside"))
  )
})

test_that("edges orient as A cites B and come only from referenced_works", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[1],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )

  sb <- read_snowball(res, return_data = TRUE, shorten_ids = TRUE)
  # `from` is always a node in the dataset; `to` may be outside it
  expect_true(all(sb$edges$from %in% sb$nodes$id))
  expect_true(!all(sb$edges$to %in% sb$nodes$id)) # the dangling refs
})

test_that("snapshot nodes use the snapshot-native schema", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[1],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )

  sb <- read_snowball(res, return_data = TRUE)
  # `page` is an API pagination artefact with no snapshot analogue; it is
  # deliberately absent rather than faked. Documented in ?pro_snowball.
  expect_false("page" %in% names(sb$nodes))
  expect_true(all(
    c("id", "snowball_oa_input", "relation", "referenced_works") %in%
      names(sb$nodes)
  ))
})

test_that("keypapers may be given as DOIs, with or without a resolver", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  # The second is a real SICI DOI containing [ ], supplied with a resolver:
  # it exercises DOI normalisation end to end through the whole snowball.
  res <- pro_snowball(
    doi = c(
      "10.1234/test.1",
      "https://doi.org/10.1577/1548-8659(1973)35[142:amosss]2.0.co;2"
    ),
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  sb <- read_snowball(res, return_data = TRUE, shorten_ids = TRUE)
  expect_setequal(sb$nodes$id[sb$nodes$snowball_oa_input], f$ids[c(1, 4)])
})

test_that("a keypaper absent from the snapshot warns rather than vanishing", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  expect_warning(
    pro_snowball(
      identifier = c(f$ids[1], "W999999999"),
      snapshot = f$root,
      output = out,
      verbose = FALSE
    ),
    "not present in the snapshot"
  )
})

test_that("no resolvable keypaper is an error, not an empty snowball", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  expect_error(
    pro_snowball(
      identifier = "W999999999",
      snapshot = f$root,
      output = out,
      verbose = FALSE
    ),
    "None of the keypapers"
  )
})

test_that("snapshot may be given as a root_dir or as the parquet dir", {
  f <- make_snapshot_fixture()
  root_dir <- dirname(f$root)

  o1 <- withr::local_tempdir()
  unlink(o1, recursive = TRUE)
  o2 <- withr::local_tempdir()
  unlink(o2, recursive = TRUE)
  a <- pro_snowball(
    identifier = f$ids[1],
    snapshot = f$root,
    output = o1,
    verbose = FALSE
  )
  b <- pro_snowball(
    identifier = f$ids[1],
    snapshot = root_dir,
    output = o2,
    verbose = FALSE
  )

  na <- read_snowball(a, return_data = TRUE)$nodes
  nb <- read_snowball(b, return_data = TRUE)$nodes
  expect_equal(sort(na$id), sort(nb$id))
})

test_that("a missing citation index names the builder that creates it", {
  tmp <- withr::local_tempdir()
  corpus <- make_tiny_corpus(tmp)
  openalexSnapshot::build_corpus_index(
    corpus = corpus,
    backend = "r",
    verbose = FALSE
  )
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  expect_error(
    pro_snowball(
      identifier = tiny_ids()[1],
      snapshot = file.path(tmp, "parquet"),
      output = out,
      verbose = FALSE
    ),
    "build_citation_index"
  )
})


test_that("provenance records the mode and the snapshot vintage", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[1],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )

  # opt-in: the default shape is unchanged
  expect_named(read_snowball(res, return_data = TRUE), c("nodes", "edges"))

  sb <- read_snowball(res, return_data = TRUE, meta = TRUE)
  expect_true("meta" %in% names(sb))
  expect_equal(sb$meta$mode, "snapshot")
  expect_equal(sb$meta$snapshot_root, f$root)
  # the vintage of the index the results are frozen at
  expect_false(is.na(sb$meta$snapshot_built_at))
  expect_match(sb$meta$keypapers, f$ids[1])

  # nodes/ is a corpus: _dataset.json names the snapshot as its source (T2)
  ds <- jsonlite::read_json(file.path(res, "nodes", "_dataset.json"))
  expect_equal(ds$writer$prefix, "snowball")
  expect_equal(ds$partition_keys, list("query", "relation"))
  q <- jsonlite::read_json(
    file.path(res, "nodes", "query=snowball", "_query.json")
  )
  expect_equal(q$source, "openalex-snapshot")
  expect_match(q$writer, "^openalexSnowball ")
  expect_equal(ds$derived_from[[1]]$source, "openalex-snapshot")

  # $nodes and $edges keep their positions
  expect_equal(names(sb)[1:2], c("nodes", "edges"))
})


test_that("chunk_limit adapts to the worker count, and is inert at workers = 1", {
  cl <- openalexSnowball:::.chunk_limit_for

  # unchanged default when sequential: pro_query()'s own default is 50
  expect_equal(cl(1000, workers = 1L), 50L)
  expect_equal(cl(10, workers = NULL), 50L)

  # ~2x as many chunks as workers, so the scheduler has slack to balance with
  expect_equal(cl(1200, workers = 6L), 50L) # capped: 100 -> 50
  expect_equal(cl(240, workers = 6L), 20L) # 240/(2*6) = 20 -> 12 chunks
  expect_equal(cl(120, workers = 6L), 10L) # 120/(2*6) = 10 -> 12 chunks

  # floored at 10: every chunk pays its own request and cursor setup
  expect_equal(cl(12, workers = 6L), 10L)
  expect_gte(cl(1, workers = 64L), 10L)

  # explicit override always wins
  expect_equal(cl(1000, workers = 6L, override = 25), 25L)
})


test_that("select= projects node columns and always keeps the structural ones", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    select = "title",
    output = out,
    verbose = FALSE
  )
  sb <- read_snowball(res, return_data = TRUE)

  # id and referenced_works are retained regardless: the first identifies
  # nodes, the second is what the edge extraction unnests.
  expect_true(all(c("id", "referenced_works", "title") %in% names(sb$nodes)))
  expect_false("publication_year" %in% names(sb$nodes))

  # and the construct is still complete
  expect_gt(nrow(sb$edges), 0L)
  expect_setequal(sb$nodes$id[sb$nodes$snowball_oa_input], f$ids[c(1, 4)])
})


test_that(".snapshot_index() knows which indexes are files and which are directories", {
  # Regression: this helper kept building "<name>_id_idx.parquet" after the ID
  # index became a hive directory. Every offline snowball against a real
  # snapshot failed with "No id index at ...works_id_idx.parquet", while the
  # whole suite stayed green -- the fixtures build their indexes fresh in
  # tempdir() and never exercise the helper.
  si <- openalexSnowball:::.snapshot_index

  # the ID index is a DIRECTORY; the DOI index is still a single file
  expect_equal(basename(si("/snap/parquet", "id")), "works_id_idx")
  expect_equal(basename(si("/snap/parquet", "doi")), "works_doi_idx.parquet")
  expect_false(grepl("\\.parquet$", si("/snap/parquet", "id")))

  # accepts the parquet dir itself, or a root containing one
  tmp <- withr::local_tempdir()
  dir.create(file.path(tmp, "parquet"), recursive = TRUE)
  expect_equal(si(tmp, "id"), file.path(tmp, "parquet", "works_id_idx"))
  expect_equal(
    si(file.path(tmp, "parquet"), "id"),
    file.path(tmp, "parquet", "works_id_idx")
  )

  expect_error(si("/snap/parquet", "nonsense"))
})

test_that("worker arguments are validated and mapped to each callee's convention", {
  # pro_request() takes workers = 1 for sequential; pro_request_parquet() and
  # openalexSnapshot's functions take NULL. .par_workers() holds that mapping in
  # one place so call sites cannot drift apart.
  pw <- openalexSnowball:::.par_workers
  expect_null(pw(1L))
  expect_null(pw(1))
  expect_null(pw(NULL))
  expect_equal(pw(6L), 6L)
  expect_type(pw(6), "integer")

  cw <- openalexSnowball:::.check_workers
  expect_equal(cw(1), 1L)
  expect_equal(cw(8L), 8L)
  for (bad in list(0, -1, 2.5, NA, "6", c(1, 2), integer(0))) {
    expect_error(cw(bad), "single positive whole number")
  }
})

test_that("pro_snowball() rejects a bad workers value before doing any work", {
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  expect_error(
    pro_snowball(identifier = "W1", workers = 0, output = out),
    "single positive whole number"
  )
  expect_false(dir.exists(out)) # failed before creating anything
})

test_that("nodes are deduplicated, with keypaper winning over citing over cited", {
  # Two independent duplication sources, one fix:
  #   * across relations (both paths) -- a keypaper that also cites another
  #     keypaper appeared twice, with contradictory snowball_oa_input;
  #   * within a relation (API path) -- pro_query() chunks cites/cited_by at 50
  #     ids, and a work citing keypapers in two chunks was written twice.
  # openalexR::oa_snowball() resolves this with nodes[!duplicated(nodes$id), ]
  # over list(paper, citing, cited); this mirrors that order.
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)

  # ids 1 and 4 are keypapers; the fixture has later works citing both, and
  # keypaper 4 itself cites keypaper 1 -- so 1 is a keypaper AND cited.
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  n <- read_snowball(res, return_data = TRUE)$nodes

  expect_equal(nrow(n), dplyr::n_distinct(n$id)) # id is a key

  # keypapers keep snowball_oa_input = TRUE and are not demoted by another relation
  kp <- f$ids[c(1, 4)] # bare ids (standard 0.2, I1)
  expect_setequal(n$id[n$snowball_oa_input], kp)
  expect_true(all(n$relation[n$id %in% kp] == "keypaper"))

  # exactly one row per keypaper, not one per relation it appears in
  expect_equal(sum(n$id %in% kp), 2L)
})

test_that("each relation partition holds each id at most once", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[c(1, 4, 7)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  n <- read_snowball(res, return_data = TRUE)$nodes

  per <- tapply(n$id, n$relation, function(x) length(x) == length(unique(x)))
  expect_true(all(unlist(per)))
})

test_that("deduplicating nodes leaves the edge set unchanged", {
  # extract_edges.sql has its own DISTINCT and LEFT JOINs nodes twice, so
  # duplicate node rows never reached the edges -- the fix must not perturb
  # them either.
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  e <- read_snowball(res, return_data = TRUE)$edges

  expect_gt(nrow(e), 0L)
  expect_equal(nrow(e), dplyr::n_distinct(paste(e$from, e$to, e$edge_type)))
  # every edge source is still a node in the (now deduplicated) set
  n <- read_snowball(res, return_data = TRUE)$nodes
  expect_true(all(e$from %in% n$id))
})

test_that("snowball_is_keypaper / snowball_is_citing / snowball_is_cited record every role a work holds", {
  # `relation` keeps only the precedence winner and is lossy by construction.
  # The booleans are aggregated over all of a work's rows before the collapse,
  # so a work that is both citing and cited says so.
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  n <- read_snowball(res, return_data = TRUE)$nodes

  expect_true(all(
    c("snowball_is_keypaper", "snowball_is_citing", "snowball_is_cited") %in%
      names(n)
  ))
  for (col in c(
    "snowball_is_keypaper",
    "snowball_is_citing",
    "snowball_is_cited"
  )) {
    expect_type(n[[col]], "logical")
    expect_false(anyNA(n[[col]]))
  }

  # every row holds at least one role, or it would not be in the set
  expect_true(all(
    n$snowball_is_keypaper | n$snowball_is_citing | n$snowball_is_cited
  ))

  # the keypapers are flagged, and snowball_oa_input agrees with snowball_is_keypaper
  kp <- f$ids[c(1, 4)] # bare ids (standard 0.2, I1)
  expect_setequal(n$id[n$snowball_is_keypaper], kp)
  expect_equal(n$snowball_oa_input, n$snowball_is_keypaper)

  # `relation` never contradicts the booleans: whatever it says, that role is
  # flagged TRUE
  expect_true(all(mapply(
    function(rel, kp_, ci, ce) {
      switch(rel, keypaper = kp_, citing = ci, cited = ce)
    },
    n$relation,
    n$snowball_is_keypaper,
    n$snowball_is_citing,
    n$snowball_is_cited
  )))
})

test_that("a work holding two roles keeps both booleans but one relation", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  # keypaper 4 cites keypaper 1, so 1 is both a keypaper and cited
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  n <- read_snowball(res, return_data = TRUE)$nodes

  multi <- n[
    (n$snowball_is_keypaper + n$snowball_is_citing + n$snowball_is_cited) > 1,
  ]
  expect_gt(nrow(multi), 0L) # the fixture does produce one
  # still exactly one row each, and precedence held
  expect_equal(nrow(n), dplyr::n_distinct(n$id))
  expect_true(all(multi$relation[multi$snowball_is_keypaper] == "keypaper"))
})

test_that("edge classification uses snowball_is_keypaper, not the lossy relation", {
  f <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  unlink(out, recursive = TRUE)
  res <- pro_snowball(
    identifier = f$ids[c(1, 4)],
    snapshot = f$root,
    output = out,
    verbose = FALSE
  )
  sb <- read_snowball(res, return_data = TRUE)

  kp <- sb$nodes$id[sb$nodes$snowball_is_keypaper]
  core <- sb$edges[sb$edges$edge_type == "core", ]
  expect_gt(nrow(core), 0L)
  # every core edge touches a keypaper, by definition
  expect_true(all(core$from %in% kp | core$to %in% kp))
})

test_that("endpoint is exposed and defaults to the public OpenAlex API", {
  for (fn in list(pro_snowball, pro_snowball_get_nodes)) {
    fm <- formals(fn)
    expect_true("endpoint" %in% names(fm))
    expect_identical(eval(fm$endpoint), "https://api.openalex.org")
  }
})

test_that("endpoint is validated and trailing slashes are stripped", {
  expect_identical(
    .check_endpoint("https://oa.internal/"),
    "https://oa.internal"
  )
  expect_identical(
    .check_endpoint("https://oa.internal///"),
    "https://oa.internal"
  )
  expect_identical(
    .check_endpoint("  https://oa.internal "),
    "https://oa.internal"
  )
  expect_identical(
    .check_endpoint("https://oa.internal"),
    "https://oa.internal"
  )
  for (bad in list(
    NULL,
    NA_character_,
    character(0),
    c("a", "b"),
    1L,
    "",
    "   "
  )) {
    expect_error(.check_endpoint(bad), "single non-empty character string")
  }
})

test_that("snapshot mode ignores endpoint and makes no request", {
  fx <- make_snapshot_fixture()
  out <- withr::local_tempdir()
  # An endpoint that cannot resolve: if any request were made, this would error.
  res <- pro_snowball(
    identifier = fx$ids[1:2],
    snapshot = fx$root,
    endpoint = "https://endpoint.invalid",
    output = out,
    verbose = FALSE
  )
  nodes <- read_snowball(res, return_data = TRUE)$nodes
  expect_gt(nrow(nodes), 0L)
  expect_true(all(
    c("snowball_is_keypaper", "snowball_is_citing", "snowball_is_cited") %in%
      names(nodes)
  ))
})

test_that("concurrent snapshot snowballs do not corrupt each other", {
  # The regression test for the failure mode this package hit twice.
  #
  # DuckDB's `temp_directory` defaults to `.tmp` *relative to the working
  # directory*, so two pro_snowball() calls started from the same directory
  # used to spill into one place and write colliding
  # duckdb_temp_storage_*.tmp files. openalexSnapshot documents that hazard
  # for its index builders; the snowball path did not guard it, and neither
  # did openalexSnapshot's own parallel lookup. Nothing in the suite would
  # have caught either, because every other test runs one call at a time.
  skip_on_cran()
  skip_if_not_installed("future")

  fx <- make_snapshot_fixture()

  # Sequential reference to compare against.
  ref <- read_snowball(
    pro_snowball(
      identifier = fx$ids,
      snapshot = fx$root,
      output = withr::local_tempdir(),
      verbose = FALSE
    ),
    return_data = TRUE
  )

  # Run from a known working directory so a stray `.tmp` is detectable, and
  # start the workers from there.
  wd <- withr::local_tempdir()
  withr::local_dir(wd)

  outs <- file.path(withr::local_tempdir(), c("run_a", "run_b"))
  old_plan <- future::plan(future::multisession, workers = 2)
  withr::defer(future::plan(old_plan))

  # Both futures are created before either is resolved, so they really do
  # overlap rather than running back to back.
  fa <- future::future(
    openalexSnowball::pro_snowball(
      identifier = fx$ids,
      snapshot = fx$root,
      output = outs[[1L]],
      verbose = FALSE
    ),
    seed = TRUE
  )
  fb <- future::future(
    openalexSnowball::pro_snowball(
      identifier = fx$ids,
      snapshot = fx$root,
      output = outs[[2L]],
      verbose = FALSE
    ),
    seed = TRUE
  )
  paths <- c(future::value(fa), future::value(fb))

  for (p in paths) {
    got <- read_snowball(p, return_data = TRUE)
    expect_equal(nrow(got$nodes), nrow(ref$nodes))
    expect_setequal(got$nodes$id, ref$nodes$id)
    expect_equal(nrow(got$edges), nrow(ref$edges))
    expect_equal(nrow(got$nodes), dplyr::n_distinct(got$nodes$id))
  }

  # Deliberately NOT asserting that no `.tmp` appeared in `wd`: verified by
  # experiment that this fixture never spills at all, even with DuckDB's own
  # working-directory-relative temp_directory restored, so such a check would
  # pass either way and assert nothing. What this test does establish is that
  # two overlapping runs each produce a complete, correct, independent result
  # -- which is what clobbered spill or a shared output would break. The
  # private-spill-directory invariant itself is asserted directly in
  # test-007 ("spill directories are private per call and per stage").
  expect_false(identical(paths[[1L]], paths[[2L]]))
})
