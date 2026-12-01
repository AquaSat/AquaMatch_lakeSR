#' @title Calculate Quantile Values for Landsat Data
#'
#' @description
#' This function processes Landsat data files, filters them based on specified criteria,
#' and calculates quantile values for selected bands. Only the columns needed
#' and the rows within the date range that pass the conservative quality filters
#' are loaded into R (see `read_clear_lakeSR()`). This function uses data.table
#' syntax for efficiency and memory use minimization.
#'
#' @param qa_files Character vector of file paths to quality-assured Landsat data files.
#' @param mission_id Character string specifying the Landsat mission ID (e.g., "LT05", "LC08").
#' @param version_id Character string specifying the version of the data.
#' @param location_info dataframe that includes location information and flags 
#' from the -a- group (a_calculate_centers)
#' @param dswe Character string specifying the Dynamic Surface Water Extent (DSWE) criteria.
#' @param start_date Date object specifying the start of the date range for analysis.
#' @param end_date Date object specifying the end of the date range for analysis.
#' @param for_corr Character string indicating which mission these data are meant
#' to be paired with.
#' @param record_length_prop Numeric value specifying the proportion of the date range required for inclusion.
#' @param bands Character vector specifying the band names to analyze.
#'
#' @returns A data.table containing quantile values for each specified band, along with metadata.
#' Returns NULL if no matching files are found.
#'
get_quantile_values <- function(qa_files, mission_id, version_id, location_info, 
                                dswe, start_date, end_date, for_corr,
                                record_length_prop, bands) {
  
  mission_name <- switch(EXPR = mission_id,
                         LT04 = "Landsat4",
                         LT05 = "Landsat5", 
                         LE07 = "Landsat7", 
                         LC08 = "Landsat8", 
                         LC09 = "Landsat9")
  
  metadata_group <- if (mission_id %in% c("LC08", "LC09")) "LS89" else "LS457"
  metadata_file <- paste0("d_qa_filter_sort/sort/", version_id, "/lakeSR_metadata_",
                          metadata_group, "_export_", version_id, ".csv")
  
  # filter files for those in arguments
  fp <- qa_files %>% 
    .[grepl(mission_name, .)] %>% 
    .[grepl(version_id, .)] %>% 
    .[grepl(paste0("_", dswe, "_"), .)]
  
  # quick reality check, return null if no files
  if (length(fp) == 0) { return( NULL ) }
  
  # only use bands that are in the file
  bands <- intersect(bands, names(RecordBatchFileReader$create(mmap_open(fp))$schema))
  
  # read in the date range of overlap, filtered conservatively for best quality
  # data: scene-level cloud cover <= 50, no clouds in the aoi, no flags for 
  # temp min/max
  data <- read_clear_lakeSR(file = fp, 
                            columns = c("lakeSR_id", "date", "sat_id", bands),
                            metadata_file = metadata_file,
                            date_range = c(start_date, end_date))
  
  # make sure all the band data are numeric values
  walk(.x = bands, 
       .f = ~ set(data, j = .x, value = as.numeric(data[[.x]])))
  
  # calculate record length needed for inclusion
  record_length <- round(time_length(interval(start_date, end_date),
                                     "years")*record_length_prop, 0)
  
  # perform some quick filters based on the flags we created upstream
  # grab the sites that are in this dataset
  sites <- location_info %>% 
    filter(lakeSR_id %in% data$lakeSR_id)
  
  quantile_seq <- seq(0.01, 0.99, 0.02)
  
  # keep sites with the necessary record length of data and calculate quantile
  # values for each band
  summarize_quantiles <- function(filtered_data, band_names) {
    # get ids that have the necessary record length of data - need to specify lubridate here
    ids <- filtered_data[, .(n_years = uniqueN(lubridate::year(date))), 
                         by = .(lakeSR_id)][n_years >= record_length]
    # filter data for those ids
    filtered_data <- filtered_data[ids, on = .(lakeSR_id)]
    
    map(band_names,
        \(b) {
          q_vec <- quantile(filtered_data[[b]], quantile_seq)
          q_dt <- data.table(quantile = names(q_vec), value = unname(q_vec))
          setnames(q_dt, "value", b)
          q_dt
        }) %>% 
      reduce(., full_join, by = "quantile") %>% 
      mutate(n_scenes = uniqueN(filtered_data$sat_id),
             n_rows = nrow(filtered_data),
             mission = mission_id, 
             for_corr = for_corr,
             dswe = dswe,
             version = version_id)
  }
  
  # optical bands
  optical_bands <- bands[bands != "med_SurfaceTemp"]
  
  if (length(optical_bands) > 0) {
    
    # grab sites most certainly without shoreline contamination for optical bands
    optical_no_shore <- sites %>% 
      filter(flag_optical_shoreline == 0)
    
    optical_quantiles <- summarize_quantiles(
      filtered_data = data[lakeSR_id %in% optical_no_shore$lakeSR_id],
      band_names = optical_bands)
    
  } else {
    
    optical_quantiles <- NULL
    
  }
  
  # and thermal
  thermal_band <- bands[bands == "med_SurfaceTemp"] 
  
  if (length(thermal_band) > 0) {
    
    # define the column to assess visibility
    thermal_flag <- switch(EXPR = mission_id, 
                           LT04 = "flag_thermal_TM_shoreline",
                           LT05 = "flag_thermal_TM_shoreline",
                           LE07 = "flag_thermal_ETM_shoreline",
                           LC08 = "flag_thermal_TIRS_shoreline",
                           LC09 = "flag_thermal_TIRS_shoreline")
    
    # filter sites for no flag in thermal band, and data for those with 
    # surface temperature
    thermal_no_shore <- filter(sites, .data[[thermal_flag]] == 0)
    
    thermal_quantiles <- summarize_quantiles(
      filtered_data = data[lakeSR_id %in% thermal_no_shore$lakeSR_id &
                             !is.na(med_SurfaceTemp)],
      band_names = thermal_band)
    
  } else {
    
    thermal_quantiles <- NULL
    
  }
  
  outlist <- list(optical_quantiles, thermal_quantiles)
  names(outlist) <- c(paste0("optical_", dswe), paste0("thermal_", dswe))
  
  outlist
  
}
