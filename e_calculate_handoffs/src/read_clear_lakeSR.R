#' @title Read Clear-Sky Rows of a lakeSR File
#'
#' @description
#' Reads only the requested columns of a lakeSR feather file and keeps only the
#' rows used for the handoff calculations: no clouds in the location's buffered
#' area (`prop_clouds` == 0), no surface temperature min/max flags, from a scene
#' with scene-level cloud cover <= 50% (from the metadata export), and,
#' optionally, within a date range. The file is memory-mapped and filtered one
#' record batch at a time, so only the rows that pass the filters are loaded
#' into memory. Row order of the file is preserved.
#'
#' @param file Character string; path to a lakeSR feather file.
#' @param columns Character vector of columns to return (the filter columns are
#' read but not returned unless listed here).
#' @param metadata_file Character string; path to the scene-level metadata
#' export with `sat_id` and `CLOUD_COVER` columns.
#' @param date_range Optional length-2 Date vector; rows outside the range
#' (inclusive) are dropped.
#'
#' @returns A data.table with the requested columns.
#'
read_clear_lakeSR <- function(file, columns, metadata_file, date_range = NULL) {
  
  # scenes with scene-level cloud cover <= 50%
  low_cloud_scenes <- fread(metadata_file, select = c("sat_id", "CLOUD_COVER"))[
    CLOUD_COVER <= 50, unique(sat_id)]
  
  if (!is.null(date_range)) {
    date_min <- Scalar$create(date_range[1])
    date_max <- Scalar$create(date_range[2])
  }
  
  reader <- RecordBatchFileReader$create(mmap_open(file))
  
  batches <- lapply(seq_len(reader$num_record_batches) - 1, \(i) {
    
    batch <- reader$get_batch(i)
    
    # a batch holds few scenes, so check those against the low cloud scenes
    # in R and only match rows against the ones that pass
    batch_scenes <- as.vector(call_function("unique", batch$sat_id))
    keep_scenes <- batch_scenes[batch_scenes %chin% low_cloud_scenes]
    if (length(keep_scenes) == 0) return(NULL)
    
    keep <- batch$prop_clouds == 0 & 
      batch$flag_temp_min == 0 & 
      batch$flag_temp_max == 0 &
      call_function("is_in", batch$sat_id, 
                    options = list(value_set = Array$create(keep_scenes),
                                   skip_nulls = TRUE))
    if (!is.null(date_range)) {
      keep <- keep & batch$date >= date_min & batch$date <= date_max
    }
    
    # Filter() drops rows where `keep` is NA, as data.table subsetting does
    as.data.frame(batch[, columns]$Filter(keep))
    
  })
  
  out <- rbindlist(batches)
  rm(batches, reader)
  out
  
}


#' @title Get Column Names and Date Range of a lakeSR File
#'
#' @description
#' Reads the column names and the date range of a lakeSR feather file without
#' loading the data (the file is memory-mapped and the date column is scanned
#' one record batch at a time).
#'
#' @param file Character string; path to a lakeSR feather file.
#'
#' @returns A list with `columns` (character vector) and `date_range` (length-2
#' Date vector).
#'
lakeSR_file_info <- function(file) {
  
  reader <- RecordBatchFileReader$create(mmap_open(file))
  
  batch_ranges <- lapply(seq_len(reader$num_record_batches) - 1, \(i) {
    dates <- reader$get_batch(i)$date
    c(as.vector(min(dates)), as.vector(max(dates)))
  })
  dates <- do.call(c, batch_ranges)
  
  list(columns = names(reader$schema),
       date_range = c(min(dates, na.rm = TRUE), max(dates, na.rm = TRUE)))
  
}
