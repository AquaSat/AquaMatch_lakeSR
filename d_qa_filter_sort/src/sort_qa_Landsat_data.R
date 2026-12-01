#' @title Sort lakeSR data into .csv files for data sharing
#'
#' @description
#' This function sorts large Landsat mission data sets (LS 5-8) into .csv data sets by
#' HUC2 and smaller Landsat mission data sets (LS4/9) into a single .csv file per
#' mission for data publication.
#'
#' The lakeSR file for the mission and DSWE setting (made by
#' `qa_and_document_LS()`, with the same columns as the .csv files) is streamed
#' a chunk of rows at a time (see stream_arrow_chunks.R). When a HUC2 is given,
#' rows are filtered to that HUC2 in Arrow before they are loaded into R, and
#' each chunk is appended to the .csv, so memory use does not grow with the size
#' of the mission.
#'
#' @param lakeSR_files vector of file paths to the lakeSR feather files (one per
#' mission and DSWE setting)
#' @param qa_identifier date string formatted yyyy-mm-dd used to version the
#' qa process. This is set in the general configuration yaml under `qa_version`
#' @param mission_info data.frame/tibble/data.table containing the columns 'mission_id'
#' (e.g. 'LT05') and 'mission_names' (e.g. 'Landsat 5').
#' @param dswe character string indicating the DSWE setting to filter the files
#' by.
#' @param HUC2 character string indicating the HUC2 the data belong to
#' @param out_dir directory to save the .csv file to (created if it doesn't
#' exist). In the pipeline, this is a folder for the QA version
#' (`d_qa_filter_sort/sort/{qa_version}/`).
#'
#' @returns file path name where output file is stored, or NULL if there is no
#' lakeSR file for the mission and DSWE setting. Silently saves a .csv file of
#' the data in `out_dir`.
#'
sort_qa_Landsat_data <- function(lakeSR_files,
                                 qa_identifier,
                                 mission_info,
                                 dswe,
                                 HUC2 = NULL,
                                 out_dir) {

  # the lakeSR file for this mission, DSWE setting and QA version
  fp <- lakeSR_files[basename(lakeSR_files) ==
                       paste0("lakeSR_",
                              str_replace(mission_info$mission_names, " ", ""),
                              "_", dswe, "_", qa_identifier, ".feather")]

  # quick reality check
  if (length(fp) == 1) {

    # make sure out_dir exists (several of these targets may run at once)
    dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

    #make a file path name
    save_to_fpn <- file.path(out_dir,
                             paste0("lakeSR_",
                                    if (!is.null(HUC2)) paste0("HUC2_", HUC2, "_"),
                                    str_replace(mission_info$mission_names, " ", ""),
                                    "_",
                                    dswe,
                                    "_v",
                                    qa_identifier,
                                    ".csv"))

    # stream the chunks (filtered to the HUC2, if given) into the csv file in
    # out_dir
    stream_chunks_to_csv(chain_arrow_chunks(fp, \(tbl, fp) filter_huc2_chunk(tbl, HUC2)),
                         save_to_fpn)

    return(save_to_fpn)

  }

}


#' @title Filter a chunk of lakeSR data to a HUC2
#'
#' @param tbl Arrow Table chunk of a lakeSR file
#' @param HUC2 optional two-digit HUC2 character string; if NULL, all rows are
#' kept
#'
#' @returns a data.table
#'
filter_huc2_chunk <- function(tbl, HUC2 = NULL) {

  if (!is.null(HUC2)) {
    tbl <- tbl$Filter(call_function("equal", tbl$GetColumnByName("huc2"),
                                    Scalar$create(HUC2)))
  }

  dt <- as.data.frame(tbl)
  # convert to DT by reference
  setDT(dt)
  dt

}


#' @title Format a chunk of QA'd data for export
#'
#' @description
#' Drops pCount columns that did not count correctly in GEE, adds the
#' lakeSR_id, dswe_filter, mission, date and huc2 columns, moves them to the
#' front, and drops `system:index`. These are the columns of the lakeSR files
#' and the sorted .csv files.
#'
#' @param dt data.table chunk of QA'd data (from `qa_and_document_LS()`)
#' @param fp file path the chunk came from (used for the DSWE setting)
#'
#' @returns a data.table
#'
format_qa_chunk <- function(dt, fp) {

  # convert to DT by reference
  setDT(dt)
  # drop some of the pCount columns that didn't count correctly in GEE
  # see issues #57, #58
  cols_to_drop <- c(
    names(dt)[endsWith(names(dt), "val")],
    names(dt)[endsWith(names(dt), "glint")],
    names(dt)[endsWith(names(dt), "thresh")],
    names(dt)[endsWith(names(dt), "zero")],
    names(dt)[endsWith(names(dt), "opac")],
    names(dt)[endsWith(names(dt), "aero")]
  )
  dt[, (cols_to_drop) := NULL]
  dt[, `:=`(
    lakeSR_id = stri_extract_last_regex(`system:index`, "\\d{4}_\\d+$"),
    dswe_filter = stri_extract_first_regex(basename(fp), "DSWE\\d+a?"),
    mission = stri_extract_first_regex(`system:index`, "L[A-Z]0\\d"),
    date = as.IDate(stri_extract_first_regex(`system:index`, "\\d{8}"), format = "%Y%m%d")
  )]
  dt[, huc2 := str_sub(lakeSR_id, 1, 2)]

  # and now pull those new columns to the front
  new_cols <- c("lakeSR_id", "dswe_filter", "mission", "sat_id", "date", "huc2")
  setcolorder(dt, c(new_cols, setdiff(names(dt), new_cols)))
  dt[, `system:index` := NULL]

  dt

}
