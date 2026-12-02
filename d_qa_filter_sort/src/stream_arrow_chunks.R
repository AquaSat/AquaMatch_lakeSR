#' @title Helpers to stream Arrow files through R in chunks
#'
#' @description
#' The collated files (Parquet) and lakeSR files (feather) are too large to
#' load whole, so the -d- functions read them a chunk at a time, process each
#' chunk in R (data.table), and write the results straight back to disk. Row
#' order is preserved throughout, and all QA steps are row-wise, so the output
#' is the same as processing the whole file in memory.
#'
#' `arrow_chunks()` returns a function that yields the next chunk of a Parquet
#' file (whole row groups) or feather file (whole record batches) as an Arrow
#' Table (NULL when done). A file with no rows yields one empty Table so that
#' downstream code still sees the columns. Feather files are read for the
#' collated files of versions published before v2026-10-29.
#'
#' `chain_arrow_chunks()` chains `arrow_chunks()` across several files and
#' applies `fun(tbl, fp)` to each chunk, returning a data.table per call (NULL
#' when all files are done).
#'
#' `stream_chunks_to_feather()` and `stream_chunks_to_csv()` drain a chunk
#' function into a single lz4-compressed feather file or a .csv file.
#'
#' @param fp,fps file path(s) to Parquet or feather (Arrow IPC) files
#' @param chunk_rows approximate number of rows per chunk (whole row groups or
#' record batches are read until at least this many rows are collected)
#' @param fun function(tbl, fp) taking an Arrow Table chunk and the file path it
#' came from, and returning a data.table
#' @param next_chunk function returning the next data.table chunk or NULL
#' @param out_fp output file path
#'

arrow_chunks <- function(fp, chunk_rows = 1e6) {

  if (grepl("\\.parquet$", fp)) {
    reader <- ParquetFileReader$create(fp)
    n <- reader$num_row_groups
    schema <- reader$GetSchema()
    get_piece <- function(i) reader$ReadRowGroup(i)
  } else {
    reader <- RecordBatchFileReader$create(ReadableFile$create(fp))
    n <- reader$num_record_batches
    schema <- reader$schema
    get_piece <- function(i) arrow_table(reader$get_batch(i))
  }
  i <- 0L
  done <- FALSE

  function() {
    if (done) return(NULL)
    if (n == 0L) {
      done <<- TRUE
      return(Table$create(schema = schema))
    }
    batches <- list()
    rows <- 0
    while (i < n && rows < chunk_rows) {
      b <- get_piece(i)
      i <<- i + 1L
      batches[[length(batches) + 1L]] <- b
      rows <- rows + b$num_rows
    }
    if (i >= n) done <<- TRUE
    do.call(concat_tables, batches)
  }

}


chain_arrow_chunks <- function(fps, fun, chunk_rows = 1e6) {

  k <- 0L
  current <- NULL

  function() {
    repeat {
      if (is.null(current)) {
        k <<- k + 1L
        if (k > length(fps)) return(NULL)
        current <<- arrow_chunks(fps[k], chunk_rows)
      }
      tbl <- current()
      if (is.null(tbl)) {
        current <<- NULL
        next
      }
      return(fun(tbl, fps[k]))
    }
  }

}


stream_chunks_to_feather <- function(next_chunk, out_fp) {

  # the first chunk sets the output schema (it may have zero rows)
  first <- next_chunk()
  if (is.null(first)) stop("No data chunks to write to ", out_fp)
  out_schema <- arrow_table(first)$schema
  pending <- first

  gen <- function() {
    repeat {
      if (!is.null(pending)) {
        dt <- pending
        pending <<- NULL
      } else {
        dt <- next_chunk()
        if (is.null(dt)) return(NULL)
      }
      if (nrow(dt) > 0) return(as_record_batch(dt, schema = out_schema))
    }
  }

  # write to a temporary directory next to the output, then move the single
  # part file into place
  tmp_dir <- tempfile("stream_", tmpdir = dirname(out_fp))
  on.exit(unlink(tmp_dir, recursive = TRUE), add = TRUE)

  write_dataset(as_record_batch_reader(gen, schema = out_schema),
                tmp_dir,
                format = "ipc",
                codec = Codec$create("lz4_frame"),
                basename_template = "part-{i}.feather",
                max_rows_per_file = 0L,
                preserve_order = TRUE,
                existing_data_behavior = "overwrite")

  src <- file.path(tmp_dir, "part-0.feather")
  if (file.exists(src)) {
    file.rename(src, out_fp)
  } else {
    # no rows at all: write an empty file with the right columns
    write_ipc_file(Table$create(schema = out_schema), out_fp, compression = "lz4")
  }

  invisible(out_fp)

}


stream_chunks_to_csv <- function(next_chunk, out_fp) {

  first <- TRUE
  repeat {
    dt <- next_chunk()
    if (is.null(dt)) break
    # always write the first chunk (so the header is written even when there
    # are no rows), then append any chunk with rows
    if (first || nrow(dt) > 0) {
      write_csv(dt, out_fp, append = !first)
      first <- FALSE
    }
  }

  invisible(out_fp)

}
