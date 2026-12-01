#' @title Read a feather or Parquet file
#'
#' @description
#' Reads a Parquet or feather (Arrow IPC) file, by file extension. The collated
#' files (-c-) are Parquet files, and were feather files for versions published 
#' before v2026-10-29, so the -d- functions that read them use this function.
#'
#' @param fp file path of the file to read
#' @param ... arguments passed to `arrow::read_parquet()` or 
#' `arrow::read_ipc_file()` (e.g. `col_select`, `as_data_frame`)
#'
#' @returns the data, as from `arrow::read_parquet()` or `arrow::read_ipc_file()`
#'
#'
read_arrow_file <- function(fp, ...) {
  if (grepl("\\.parquet$", fp)) {
    arrow::read_parquet(fp, ...)
  } else {
    arrow::read_ipc_file(fp, ...)
  }
}
