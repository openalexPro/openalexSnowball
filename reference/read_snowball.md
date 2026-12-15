# Read snowball from Parquet Dataset

This function reads a snowball from Apache Parquet format and returns a
list containing nodes and edges, which can be either Arrow Datasets or
`tibble`s.

## Usage

``` r
read_snowball(
  snowball = NULL,
  edge_type = c("core", "extended", "outside"),
  return_data = FALSE,
  shorten_ids = FALSE,
  meta = FALSE
)
```

## Arguments

- snowball:

  The directory of the Parquet files as poppulater by
  [`pro_snowball()`](https://openalexpro.github.io/openalexSnowball/reference/pro_snowball.md).

- edge_type:

  type of the returned edges. Possible values are:

  - **`core`**: only edges from or to the keypapers are selected

  - **`extended`**, only edges between the `nodes` are selected (this
    includes `core` edges)

  - **`outside`**: only edges where either the `from` or the `to` is not
    in `nodes` multiple are allowed.

- return_data:

  Logical indicating whether to return an `ArrowObject` representing the
  corpus (default) or a `tibble` containing the whole corpus shou,d be
  returned.

- shorten_ids:

  Kept for compatibility. Snowballs written since ecosystem standard 0.2
  already carry bare ids (`W2741809807`), so this changes nothing for
  them. For an older snowball with URL ids
  (`https://openalex.org/W2741809807`), `TRUE` returns them bare.

- meta:

  Also return provenance as a third list element `meta`: how the
  snowball was produced (`api` or `snapshot`), the snapshot path and the
  vintage of the citation index it was built from, the resolved
  keypapers, and package versions. Defaults to `FALSE`, which keeps the
  return shape `list(nodes, edges)`. The sidecar is written to disk
  either way.

## Value

A list containing two elements: nodes and edges, which are either
`ArrowObject` representing the corpus or `tibble`s containing the data
(plus `meta` when `meta = TRUE`).

`nodes` has one row per OpenAlex work – `id` is a key – and carries the
role columns described below.

## Node roles

A work can hold more than one role in the same snowball: a keypaper that
cites another keypaper is both a keypaper and a citing work, and a work
can both cite one keypaper and be cited by another. Because `id` is a
key, those roles cannot each get their own row, so they are three
independent flags on the single row:

- `snowball_is_keypaper` – the work is one of the supplied keypapers.

- `snowball_is_citing` – the work cites at least one keypaper.

- `snowball_is_cited` – the work is cited by at least one keypaper.

Any combination can be `TRUE`, and at least one always is. Filter on
these:

    sb <- read_snowball(path, return_data = TRUE)

    subset(sb$nodes, snowball_is_citing)              # everything citing a keypaper
    subset(sb$nodes, snowball_is_citing & snowball_is_cited)   # works in both directions
    subset(sb$nodes, !snowball_is_keypaper)           # the snowballed neighbourhood

`relation` is also present and is the hive partition key of `nodes/`,
but it records only the **highest-precedence** role (`keypaper` \>
`citing` \> `cited`). A work that is both citing and cited reports
`relation = "citing"`, so `relation == "cited"` does **not** find every
cited work – `snowball_is_cited` does. Use `relation` for partition
pruning and the booleans for filtering.

The flags describe a work's role *in this snowball*, not a property of
the work: the same paper can be `snowball_is_cited` in one snowball and
`snowball_is_citing` in another.
