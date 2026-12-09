---
name: openalex-snowball
description: Run citation snowball searches with openalexSnowball — from seed papers (keypapers, as OpenAlex IDs or DOIs) find the works citing them and the works they cite, written to disk as Parquet nodes and edges with pro_snowball() and read back with read_snowball(), via the OpenAlex API or offline from a local OpenAlex snapshot. Use when the user wants forward or backward citation chasing, a citation network around key papers, to filter nodes by snowball_is_keypaper / snowball_is_citing / snowball_is_cited, to choose core, extended or outside edges, to resume an interrupted snowball, or to tune workers, select= or the DuckDB memory settings for large snowballs.
---

# openalexSnowball: citation snowball searches

openalexSnowball follows citation links outward from seed papers (*keypapers*):
the works that cite them (forward) and the works they cite (backward). The result
is written as partitioned Parquet, so it is bounded by disk, not memory. Two
backends give the same output layout: the OpenAlex API (through openalexPro) and
a local OpenAlex snapshot (offline, frozen at the snapshot's vintage).

## Main workflow

```r
library(openalexSnowball)

out <- pro_snowball(
  identifier = c("W2741809807", "W2755950973"),   # or doi = c("10.…", …)
  output     = "snowball"                         # persistent folder
)

sb <- read_snowball(out, return_data = TRUE)      # list(nodes, edges)
sb$nodes
sb$edges
subset(sb$nodes, !snowball_is_keypaper)                    # the snowballed neighbourhood
subset(sb$nodes, snowball_is_citing & snowball_is_cited)            # works in both directions
```

- Give **either** `identifier` (OpenAlex IDs) **or** `doi`, not both.
- `pro_snowball()` returns the `output` folder. The default `output` is a
  `tempfile()` that disappears with the R session; pass a real folder.
- `verbose = TRUE` prints progress.

## Reading results

`read_snowball(snowball, edge_type = c("core", "extended", "outside"),
return_data = FALSE, shorten_ids = FALSE, meta = FALSE)`

- `return_data = FALSE` (default) returns Arrow datasets, so large snowballs stay
  on disk; `TRUE` returns tibbles.
- `edge_type`: `core` (an endpoint is a keypaper, both endpoints in the nodes),
  `extended` (both endpoints in the nodes, neither a keypaper), `outside` (one
  endpoint is not in the nodes). The types are mutually exclusive; several give a
  union. Default: all three.
- `meta = TRUE` adds a third element `meta`: backend (`api`/`snapshot`), snapshot
  path and citation-index vintage, resolved keypapers, package versions.
- IDs are bare (`W2741809807`). `shorten_ids` only matters for old snowballs with
  URL ids.

## Node roles

`id` is a key: each work appears once. Roles are three independent flags,
`snowball_is_keypaper`, `snowball_is_citing` (cites a keypaper), `snowball_is_cited` (cited by a keypaper);
any combination can be `TRUE`. `relation` is the partition key below `query=<name>/` (`name`, default `"snowball"`) and
holds only the highest-precedence role (`keypaper` > `citing` > `cited`), so
`relation == "cited"` misses works that are also citing. Filter on the flags.

## Offline: from a local snapshot

```r
pro_snowball(
  identifier = keypapers,
  snapshot   = "/path/to/openalex",                    # root or its parquet/
  select     = c("id", "doi", "title", "publication_year"),
  workers    = 6,
  output     = "snowball_offline"
)
```

- Needs the indexes from `openalexSnapshot::build_corpus_index()` and
  `build_citation_index()`, plus `build_doi_index()` when keypapers are DOIs.
- `select` (snapshot only) keeps fewer node columns; `id` and `referenced_works`
  are always kept. This is the biggest speed-up: record retrieval is ~90% of the
  run, and `abstract` alone is very large.
- `max_results` (snapshot only, default `100000L`) refuses to expand a keypaper
  with more citing works than this.
- Snapshot nodes carry the corpus columns plus `snowball_oa_input` and `relation`; there is
  no `page` column, so node columns differ from API mode.
- **Pass all keypapers in one call**, not a loop: cost grows much slower than the
  number of keypapers. To keep groups apart, join the edges back to each group's
  keypaper ids afterwards.

## API mode options

- `workers` (default `1`): parallel fetching and conversion. More workers means
  more concurrent requests; stay within your OpenAlex rate limit.
- `chunk_limit`: keypaper ids per filter URL; `NULL` derives it from `workers`
  (50 at `workers = 1`).
- `endpoint` (default `"https://api.openalex.org"`): e.g. a self-hosted OpenAlex
  instance or a mock server.
- The API key is openalexPro's: keyring entry `API_openalex`, setting `api_key`
  of openalexPro (see `openalex-ecosystemcore`).

## Large runs, resume and DuckDB settings

- `resume = TRUE` continues an interrupted run in the same `output`, skipping
  finished stages and chunks. Changing keypapers, `snapshot`, `endpoint`,
  `max_results` or `select` is an error; `workers`, `verbose` and
  `duckdb_config` may change.
- `keep_intermediates = TRUE` keeps the `*_json` / `*_parquet` working folders.
- `duckdb_config`: a list of fields of `snowball_duckdb_config()`
  (`memory_limit`, `temp_dir`, `threads`, `concurrency`, …). Fields resolve per
  field: argument > setting > package default. When several `pro_snowball()`
  calls run at once, declare it so memory and threads are divided:

```r
openalexEcosystemCore::eco_set("openalexSnowball",
                               duckdb_config = list(concurrency = 4))
# saved across sessions; .save = FALSE for this session only
snowball_duckdb_config(memory_limit = "8GB", concurrency = 4)
```

## Output layout

```
snowball/
├── nodes/                  # the works: query=<name>/relation=<relation>/; _dataset.json
├── edges/                  # from, to, partitioned by edge_type=
├── snowball_meta.parquet   # provenance (read_snowball(meta = TRUE))
└── _snowball_run.parquet   # run parameters, used by resume
```

## Pitfalls

- Default `output` is temporary: no resume across sessions, results lost on exit.
- Do not loop `pro_snowball()` over keypaper groups in snapshot mode; pool them.
- `relation` is lossy; use `snowball_is_keypaper` / `snowball_is_citing` / `snowball_is_cited`.
- A heavily cited keypaper can bring in hundreds of thousands of citing works;
  check its citation count first, or use `max_results` offline.

## Related skills

- `openalex-snowball-search` — snowballing as part of a review.
- `openalex-build-corpus` — the search corpus and local snapshots.
- `openalex-screen-relevance`, `openalex-export-references` — next steps for the nodes.
- `openalex-ecosystemcore` — settings and API keys.
