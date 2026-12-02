#' @title Get Matched Landsat Data for Paired Missions
#'
#' @description
#' This function loads, processes, and matches Landsat data from paired missions
#' ('early' and 'late'): observations of the same location by both missions
#' within one day of each other. Only the columns needed for the handoffs are
#' read, and only rows that could be matched (within the dates both missions
#' have data) and that pass the conservative quality filters are loaded into R
#' (see `read_clear_lakeSR()`). This function uses data.table syntax for
#' efficiency and memory use minimization.
#'
#' @param files Character string specifying the directory path and file names of the feather files.
#' @param dswe Character string specifying the Dynamic Surface Water Extent (DSWE) criteria.
#' @param qa_version Character string specifying the qa version identifier (YYYY-MM-DD)
#' @param early_LS_mission Character string specifying the early Landsat mission (e.g., "Landsat5", "Landsat7").
#' @param late_LS_mission Character string specifying the late Landsat mission (e.g., "Landsat8", "Landsat9").
#'
#' @returns A data.table containing matched Landsat data from early and late
#' periods: `lakeSR_id` and the `date`, `sat_id`, and median band columns of
#' each mission, prefixed `early_` and `late_`. Rows are ordered by `lakeSR_id`
#' and early-mission date.
#'
#'
get_matches <- function(files, dswe, qa_version,
                        early_LS_mission, late_LS_mission){

  # locate files ------------------------------------------------------------

  find_file <- function(mission) {
    files %>%
      .[grepl(mission, .)] %>%
      .[grepl(qa_version, .)] %>%
      .[grepl(paste0("_", dswe, "_"), .)]
  }
  early_file <- find_file(early_LS_mission)
  late_file <- find_file(late_LS_mission)

  metadata_file <- function(mission) {
    group <- if (mission %in% c("Landsat8", "Landsat9")) "LS89" else "LS457"
    paste0("d_qa_filter_sort/sort/", qa_version, "/lakeSR_metadata_",
           group, "_export_", qa_version, ".csv")
  }

  # columns and date overlap ------------------------------------------------

  early_info <- lakeSR_file_info(early_file)
  late_info <- lakeSR_file_info(late_file)
  
  # median band columns in both files
  bands <- intersect(grep("^med_", early_info$columns, value = TRUE),
                     grep("^med_", late_info$columns, value = TRUE))
  columns <- c("lakeSR_id", "date", "sat_id", bands)
  
  # matches are within one day, so only rows within a day of the other 
  # mission's date range can be matched
  early_range <- early_info$date_range
  late_range <- late_info$date_range
  
  # load filtered data ------------------------------------------------------

  # low cloud cover, no clouds in aoi, no flags for temp min/max
  early <- read_clear_lakeSR(file = early_file,
                             columns = columns,
                             metadata_file = metadata_file(early_LS_mission),
                             date_range = late_range + c(-1, 1))
  late <- read_clear_lakeSR(file = late_file,
                            columns = columns,
                            metadata_file = metadata_file(late_LS_mission),
                            date_range = early_range + c(-1, 1))

  # make paired dataset ------------------------------------------------------

  # setkey() is a stable sort, so ties keep file order
  setkeyv(early, c("lakeSR_id", "date"))
  setkeyv(late, c("lakeSR_id", "date"))
  early[, early_row := .I]
  late[, late_row := .I]

  # find row pairs where the late date is within a day of the early date as
  # three equi-joins (dates are whole days)
  late_keys <- late[, .(lakeSR_id, date, late_row)]
  pairs <- rbindlist(lapply(-1:1, \(offset) {
    late_keys[early[, .(lakeSR_id, date = date + offset, early_row)],
              .(early_row, late_row),
              on = .(lakeSR_id, date), nomatch = NULL, allow.cartesian = TRUE]
  }))
  # order by early row, then late row
  setorder(pairs, early_row, late_row)

  early[, early_row := NULL]
  late[, late_row := NULL]
  setnames(early, setdiff(names(early), "lakeSR_id"),
           paste0("early_", setdiff(names(early), "lakeSR_id")))
  setnames(late, names(late), paste0("late_", names(late)))

  matched <- cbind(early[pairs$early_row],
                   late[pairs$late_row, !"late_lakeSR_id"])

  # do some cache-clearing
  rm(early, late, pairs, late_keys)
  gc()

  matched

}
