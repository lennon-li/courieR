# Run an R command in the background and log output

Run an R command in the background and log output

## Usage

``` r
dispatch(
  project_path,
  expr,
  phase,
  label,
  rscript_path = NULL,
  timeout_sec = 600L
)
```

## Arguments

- project_path:

  Path to the project

- expr:

  R code as text, a quoted expression, or a zero-argument function.

- phase:

  Character: "baseline" or "post_migration"

- label:

  Character: "document", "test", or "check"

- rscript_path:

  Optional path to the Rscript executable. By default the job uses the
  running R installation. A supplied executable runs with `--vanilla`
  and its own library paths.

- timeout_sec:

  Maximum elapsed seconds for the job. Use `Inf` to disable the timeout.

## Value

A list with process info

## Examples

``` r
# \donttest{
  tmp <- tempdir()
  job <- dispatch(tmp, "message('hello')", "baseline", "document")
  job$process$wait()
  job$process$get_result()
#> NULL
# }
```
