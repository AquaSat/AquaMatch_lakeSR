#' @title Download and collate the raw GEE files from Drive
#'
#' @description
#' The GEE pull (-b-) exports thousands of .csv files to Drive: scene metadata
#' files, and site files per mission group (LS457, LS89), WRS path-row, and
#' chunk of sites. Each site file summarizes all DSWE variants (e.g.
#' LSC2_poi_site_LS89_C2_SRST_DSWEcombo1-1a_029027_0_v2026-10-22.csv), with
#' the columns for each variant prefixed with the variant name and two
#' underscores (e.g. "DSWE1a__med_Blue").
#'
#' These functions download the raw files one at a time, add their rows to the
#' collated files, and delete each raw file once its rows are read, so that the
#' raw files (303 GB for v2026-10-29) are never all on disk at once. Collated
#' files are zstd-compressed Parquet files saved in
#' `c_collate_Landsat_data/mid/{run_date}/`: one metadata file per mission
#' group, and one site file per mission, first two digits of the WRS path, and
#' DSWE variant. Downloads are temporarily saved in
#' `c_collate_Landsat_data/down/{run_date}/`, which is emptied when each
#' function is done.
#'
#' - `drive_csvs()` lists the .csv files in the GEE export folder on Drive,
#'   with their size, keeping the most recently created file when names are
#'   duplicated (e.g. when a path-row was re-exported).
#' - `download_drive_csv()` downloads one file (up to 3 attempts), and stops if
#'   the download does not match the size of the file on Drive.
#' - `collate_metadata_from_drive()` collates the metadata files for a mission
#'   group (these are small, so are read in memory).
#' - `collate_sites_from_drive()` collates the site files for a mission group
#'   and first two digits of the WRS path, streaming rows into the collated
#'   files in row groups of `rows_per_group` rows.
#'
#' Site files are read with the same Arrow .csv reader and column types as in
#' previous versions (`system:index` as text, all other columns as numbers).
#' For each DSWE variant, the columns shared by all variants and the variant's
#' columns (without the prefix) are kept, in export order, and site-scenes
#' without a summary for the variant (no `med_Blue`) are dropped. A `source`
#' column holds the name of the per-variant file that previous versions made
#' when splitting the site files (e.g.
#' LSC2_poi_site_LS89_C2_SRST_DSWE1_029027_0_v2026-10-22.csv). Site files
#' already exported per variant (e.g. "_DSWE1_") are collated as they are.
#' Empty files on Drive are skipped with a warning.
#'
#' @param drive_contents dribble of the GEE export folder on Drive
#' (`c_Drive_folder_contents`)
#' @param id,name,size Drive id, name, and size (bytes) of the file
#' @param directory local folder to download the file to
#' @param mission_group mission group, "LS457" or "LS89"
#' @param WRS_prefix first two digits of the WRS path (e.g. "02")
#' @param dswe character vector of DSWE variants to collate (e.g.
#' c("DSWE1", "DSWE1a"))
#' @param yml data frame of the GEE run configuration (`b_yml_poi`)
#' @param rows_per_group number of rows per Parquet row group. Larger row
#' groups compress slightly better (~62% of the feather size at 1 million rows,
#' ~64% at 500,000) but are held in memory until written: up to one row group
#' per mission and DSWE variant at a time.
#' @param depends target object; any target that must be run prior to this
#' function. Defaults to NULL.
#'
#' @returns `drive_csvs()`: the filtered dribble, with `drive_size`.
#' `download_drive_csv()`: the local file path. `collate_metadata_from_drive()`
#' and `collate_sites_from_drive()`: the file paths of the collated files.
#'
#'
drive_csvs <- function(drive_contents) {
  drive_contents %>%
    filter(grepl("\\.csv$", name)) %>%
    mutate(drive_size = as.numeric(map_chr(drive_resource, \(r) as.character(r$size %||% NA))),
           created = map_chr(drive_resource, \(r) r$createdTime %||% NA_character_)) %>%
    arrange(name, desc(created)) %>%
    distinct(name, .keep_all = TRUE) %>%
    # same order as the files were listed locally in previous versions
    slice(order(name))
}


download_drive_csv <- function(id, name, size, directory) {

  fp <- file.path(directory, name)
  # download to a temporary name, and rename when complete
  tmp <- paste0(fp, ".part")
  ok <- FALSE
  for (attempt in 1:3) {
    ok <- tryCatch({
      drive_download(file = as_id(id), path = tmp, overwrite = TRUE)
      isTRUE(file.size(tmp) == size)
    }, error = function(e) {
      message("Download attempt ", attempt, " failed for ", name, ": ",
              conditionMessage(e))
      FALSE
    })
    if (ok) break
  }
  if (!ok) {
    unlink(tmp)
    stop("Could not download ", name, " from Drive (or it did not match its ",
         "size on Drive) after 3 attempts. Re-run the pipeline to try again.",
         call. = FALSE)
  }
  file.rename(tmp, fp)
  fp

}


# temporary download folder for a collation target, emptied on exit of the
# calling function
make_download_dir <- function(yml, label, envir = parent.frame()) {
  directory <- file.path("c_collate_Landsat_data/down", yml$run_date, label)
  unlink(directory, recursive = TRUE)
  dir.create(directory, recursive = TRUE)
  withr::defer(unlink(directory, recursive = TRUE), envir = envir)
  directory
}


warn_empty <- function(files) {
  empty <- files$name[files$drive_size == 0]
  if (length(empty) > 0) {
    warning(sprintf("Skipping %d empty file(s) on Drive:\n%s", length(empty),
                    paste(empty, collapse = "\n")),
            call. = FALSE)
  }
  files[files$drive_size > 0, ]
}


collate_metadata_from_drive <- function(drive_contents,
                                        mission_group,
                                        yml,
                                        depends = NULL) {

  files <- drive_csvs(drive_contents) %>%
    filter(grepl("metadata", name), grepl(mission_group, name))
  if (nrow(files) == 0) {
    stop("No ", mission_group, " metadata files in the GEE export folder on Drive.",
         call. = FALSE)
  }
  files <- warn_empty(files)

  out_dir <- file.path("c_collate_Landsat_data/mid", yml$run_date)
  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  out_fp <- file.path(out_dir,
                      paste0(yml$proj, "_collated_metadata_", mission_group,
                             "_", yml$run_date, ".parquet"))
  download_dir <- make_download_dir(yml, paste0("metadata_", mission_group))

  drive_auth(email = yml$google_email)
  local_drive_quiet()

  # metadata is small relative to site data, so read in memory with
  # data.table, deleting each file once read
  data_mg <- rbindlist(
    map(seq_len(nrow(files)), \(i) {
      fp <- download_drive_csv(files$id[i], files$name[i], files$drive_size[i],
                               download_dir)
      data <- tryCatch(fread(fp), error = function(e) NULL)
      unlink(fp)
      data
    }),
    use.names = TRUE, fill = TRUE)

  # write to a temporary name, and rename when complete
  write_parquet(data_mg, paste0(out_fp, ".part"),
                compression = "zstd", compression_level = 3,
                chunk_size = 5e5)
  file.rename(paste0(out_fp, ".part"), out_fp)

  out_fp

}


collate_sites_from_drive <- function(drive_contents,
                                     mission_group,
                                     WRS_prefix,
                                     dswe,
                                     yml,
                                     rows_per_group = 5e5,
                                     depends = NULL) {

  # site files for this mission group and WRS path prefix (anchored to the
  # 6-digit WRS path-row in the file name)
  files <- drive_csvs(drive_contents) %>%
    filter(!grepl("metadata", name),
           grepl(mission_group, name),
           grepl(paste0("_", WRS_prefix, "[0-9]{4}_"), name))
  if (nrow(files) == 0) {
    stop("No ", mission_group, " site files for WRS paths beginning with ",
         WRS_prefix, " in the GEE export folder on Drive.", call. = FALSE)
  }
  files <- warn_empty(files)

  missions <- if (mission_group == "LS457") c("LT04", "LT05", "LE07") else c("LC08", "LC09")

  out_dir <- file.path("c_collate_Landsat_data/mid", yml$run_date)
  dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)
  out_fp <- function(m, v) {
    file.path(out_dir,
              paste0(yml$proj, "_collated_sites_", m, "_", WRS_prefix, "_", v,
                     "_", yml$run_date, ".parquet"))
  }
  download_dir <- make_download_dir(yml, paste0(mission_group, "_", WRS_prefix))

  # one output per mission and DSWE variant: rows are buffered until a row
  # group is full, then written to a Parquet file with a temporary name
  outputs <- new.env()
  for (m in missions) for (v in dswe) {
    outputs[[paste(m, v)]] <- list(fp = out_fp(m, v), buffer = list(), rows = 0,
                                   writer = NULL, sink = NULL)
  }
  # column names for each variant, from the first file (all files should match)
  variant_cols <- list()

  flush <- function(key) {
    o <- outputs[[key]]
    if (o$rows == 0) return(invisible(NULL))
    tbl <- do.call(concat_tables, o$buffer)
    if (is.null(o$writer)) {
      o$sink <- FileOutputStream$create(paste0(o$fp, ".part"))
      o$writer <- ParquetFileWriter$create(
        tbl$schema, o$sink,
        properties = ParquetWriterProperties$create(column_names = names(tbl),
                                                    compression = "zstd",
                                                    compression_level = 3))
    }
    o$writer$WriteTable(tbl, chunk_size = o$rows)
    o$buffer <- list()
    o$rows <- 0
    outputs[[key]] <- o
    invisible(NULL)
  }

  # if the function stops, close any open files and remove partial outputs
  done <- FALSE
  on.exit({
    if (!done) {
      for (key in ls(outputs)) {
        o <- outputs[[key]]
        if (!is.null(o$sink)) try(o$sink$close(), silent = TRUE)
        unlink(paste0(o$fp, ".part"))
      }
    }
  }, add = TRUE)

  drive_auth(email = yml$google_email)
  local_drive_quiet()

  for (i in seq_len(nrow(files))) {

    name <- files$name[i]
    fp <- download_drive_csv(files$id[i], name, files$drive_size[i], download_dir)

    # read with the column types used in previous versions: index is a string,
    # everything else is numeric. The file is read a block of rows at a time
    # (~64 MB of text), so memory use does not grow with the size of the file.
    header <- names(fread(fp, nrows = 0))
    csv_schema <- arrow::schema(
      c(list(field("system:index", utf8())),
        lapply(setdiff(header, "system:index"), \(col) field(col, float64())))
    )
    reader <- open_dataset(fp, format = "csv", schema = csv_schema,
                           read_options = list(block_size = 64 * 1024^2,
                                               skip_rows = 1, # header is supplied by the schema
                                               column_names = header)) %>%
      as_record_batch_reader()

    combined <- grepl("_DSWEcombo", name)
    file_variants <- if (combined) {
      paste0("DSWE", str_split_1(str_extract(name, "(?<=_DSWEcombo)[^_]+"), "-"))
    } else {
      str_extract(name, "(?<=_)DSWE[0-9a]+(?=_)")
    }

    while (!is.null(batch <- reader$read_next_batch())) {

      raw <- arrow_table(batch)

      for (v in intersect(file_variants, dswe)) {

        if (combined) {
          # shared columns and this variant's columns, in export order
          is_variant <- grepl("^DSWE[0-9a]+__", header)
          keep <- header[!is_variant | startsWith(header, paste0(v, "__"))]
          tbl <- raw[, keep]
          tbl <- tbl$RenameColumns(sub(paste0("^", v, "__"), "", keep))
          # drop site-scenes without a summary for this variant
          tbl <- tbl$Filter(call_function("is_valid", tbl$GetColumnByName("med_Blue")))
          source_name <- str_replace(name, "_DSWEcombo[^_]+_", paste0("_", v, "_"))
        } else {
          tbl <- raw
          source_name <- name
        }

        # every file should have the same columns as the first one; reorder if
        # they are in a different order, and stop if they differ
        if (is.null(variant_cols[[v]])) {
          variant_cols[[v]] <- names(tbl)
        } else if (!identical(names(tbl), variant_cols[[v]])) {
          if (!setequal(names(tbl), variant_cols[[v]])) {
            stop("The columns of ", name, " (", v, ") differ from those of the ",
                 "other ", mission_group, " site files for WRS paths beginning ",
                 "with ", WRS_prefix, ".", call. = FALSE)
          }
          tbl <- tbl[, variant_cols[[v]]]
        }

        tbl$source <- rep(source_name, tbl$num_rows)

        # route rows to the output for their mission (from system:index)
        row_mission <- str_extract(as.vector(tbl$GetColumnByName("system:index")),
                                   "L[TEMC]0[4-9]")
        for (m in missions) {
          rows <- which(row_mission == m)
          if (length(rows) == 0) next
          key <- paste(m, v)
          o <- outputs[[key]]
          o$buffer[[length(o$buffer) + 1L]] <- tbl[rows, ]
          o$rows <- o$rows + length(rows)
          outputs[[key]] <- o
          if (o$rows >= rows_per_group) flush(key)
        }

      }

    }

    # free the Arrow memory of this file before reading the next (R does not
    # see Arrow memory, so would not otherwise collect it promptly), then
    # delete the downloaded file
    reader <- NULL
    batch <- NULL
    raw <- NULL
    tbl <- NULL
    gc()
    unlink(fp)

  }

  # write what is left, close the files, and give them their final names
  for (m in missions) for (v in dswe) {
    key <- paste(m, v)
    flush(key)
    o <- outputs[[key]]
    if (is.null(o$writer)) {
      # no rows for this mission: write an empty file with the right columns so
      # downstream targets find every expected output
      if (is.null(variant_cols[[v]])) {
        stop("No ", v, " data in the ", mission_group, " site files for WRS ",
             "paths beginning with ", WRS_prefix, ".", call. = FALSE)
      }
      empty <- arrow::schema(
        c(list(field("system:index", utf8())),
          lapply(setdiff(variant_cols[[v]], "system:index"), \(col) field(col, float64())),
          list(field("source", utf8())))
      )
      write_parquet(Table$create(schema = empty), paste0(o$fp, ".part"),
                    compression = "zstd", compression_level = 3)
    } else {
      o$writer$Close()
      o$sink$close()
    }
    file.rename(paste0(o$fp, ".part"), o$fp)
  }
  done <- TRUE

  sort(map_chr(ls(outputs), \(key) outputs[[key]]$fp))

}
