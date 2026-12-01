#' @title Apply Quality Assurance of Landsat data and document data loss
#' 
#' @description
#' The qa_and_document_LS function performs quality assurance (QA) filtering on 
#' Landsat data files based on specified thresholds. It processes the collated
#' files for a mission and DSWE setting, applies multiple filtering criteria,
#' formats the data for export (`format_qa_chunk()`, see
#' sort_qa_Landsat_data.R), saves the result as a single lakeSR feather file,
#' and optionally generates a summary of dropped records with a visualization.
#'
#' @param mission_info data.frame/tibble/data.table containing the columns 'mission_id'
#' (e.g. 'LT05') and 'mission_names' (e.g. 'Landsat 5'). 
#' @param dswe character string indicating the DSWE setting to filter the files
#' by. 
#' @param metadata_files vector of file paths to the metadata files associated 
#' with the Landsat stack
#' @param collated_files vector of file paths to the collated Landsat data files 
#' to be processed: Parquet files, or feather files for versions published 
#' before v2026-10-29.
#' @param min_no_pixels Minimum number of pixels contributing to the summary 
#' statistics in the pCount_*dswe* column required for a record to be retained. 
#' @param thermal_threshold Minimum acceptable value for the median surface 
#' temperature (in Kelvin). Default: 273.15.
#' @param thermal_maximum Maximum acceptable value for the median surface 
#' temperature (in Kelvin). Default: 313.15.
#' @param ir_threshold Maximum acceptable value for NIR/SWIR bands for glint 
#' filtering. Default: 0.1
#' @param document_drops Boolean, whether to generate a summary of dropped 
#' records and save it as a plot. Default: TRUE
#' @param qa_identifier date string formatted yyyy-mm-dd used to version the 
#' qa process. This is set in the general configuration yaml under `qa_version`
#' @param out_dir Directory where the lakeSR file should be saved. Will be
#' created if it doesn't exist. In the pipeline, this is a folder for the QA 
#' version (`d_qa_filter_sort/out/{qa_version}/`).
#' 
#' @returns The file path of the lakeSR file (e.g. 
#' `lakeSR_Landsat5_DSWE1_{qa_identifier}.feather`), or NULL with a warning if
#' there are no collated files for the mission and DSWE setting. Silently saves 
#' figures displaying dropped observations if `document_drops = TRUE` in 
#' `d_qa_filter_sort/out`.
#' 
qa_and_document_LS <- function(mission_info,
                               dswe, 
                               metadata_files,
                               collated_files,
                               min_no_pix = 8, 
                               thermal_threshold = 273.15,
                               thermal_maximum = 313.15,
                               ir_threshold = 0.1,
                               document_drops = TRUE,
                               qa_identifier,
                               out_dir) {
  
  # check DSWE arguments:
  if (!dswe %in% c("DSWE1", "DSWE1a", "DSWE3")) {
    stop("The provided dswe argument is not recognized. Check that it is one of\n
         the following and retry: `DSWE1`, `DSWE1a`, `DSWE3`",
         call. = TRUE)
  }
  
  # make sure specified out_dir exists
  if (!dir.exists(out_dir)) {
    dir.create(out_dir, recursive = TRUE)
  }
  
  # filter collated files list to those with specified mission/dswe files 
  # (sorted, so rows are always in the same order)
  mission_files <- collated_files %>% 
    .[grepl(mission_info$mission_id, .)] %>% 
    .[grepl(paste0("_", dswe, "_"), .)] %>% 
    sort()
  
  # make sure there are files that exist with those filters
  if (length(mission_files) > 0) {
    
    # read in appropriate metadata for filtering
    metadata_fn <- metadata_files %>% 
      .[grepl(str_extract(mission_info$mission_names, "\\d"), str_extract(basename(.), "LS\\d+"))]
    # make the name for image quality, since it changes through mission groups
    image_qual_name <- if (mission_info$mission_id %in% c("LT04", "LT05", "LE07")) {
      "IMAGE_QUALITY"
    } else {
      "IMAGE_QUALITY_OLI"
    }
    # only the scene id and image quality are needed from the metadata. Keep 
    # the scene ids with image quality >= 8; filtering sites to these ids is 
    # the same as joining image quality and filtering for >= 8.
    metadata <- read_arrow_file(metadata_fn, 
                             col_select = c("system:index", all_of(image_qual_name)))
    setDT(metadata)
    setnames(metadata, c("sat_id", "image_qual"))
    good_sat_ids <- unique(metadata[image_qual >= 8, sat_id])
    rm(metadata)
    
    # store pcount column name via dswe designation
    pCount_column <- paste0("pCount_", tolower(dswe))
    
    # decimal places for optical data, set by radiometric resolution: 3 for the 
    # 8-bit TM/ETM+ sensors (Landsat 4, 5, 7), 4 for the 12-bit OLI sensor 
    # (Landsat 8), and 5 for the 14-bit OLI-2 sensor (Landsat 9)
    optical_digits <- switch(mission_info$mission_id, LC09 = 5, LC08 = 4, 3)
    
    
    # stream the qa process across designated files ---------------------------
    
    # The files are streamed through the QA steps and formatted for export a
    # chunk of rows at a time (see stream_arrow_chunks.R) so that memory use
    # does not grow with file size, and written to a single lakeSR file. Every
    # QA step acts row by row, so this gives the same result as processing the
    # whole file at once. Dropped rows are tallied per chunk.
    counts <- c(all_data = 0, image_qual = 0, 
                valid_thresh = 0, ir_glint_thresh = 0)

    qa_chunk <- function(tbl, fp) {

      data <- as.data.frame(tbl)
      setDT(data)
      data[, sat_id := stri_replace_last_regex(`system:index`, "_\\d{4}_\\d+$", "")]
      counts["all_data"] <<- counts["all_data"] + nrow(data)

      # filter for image quality >= 8
      data <- data[sat_id %chin% good_sat_ids]
      counts["image_qual"] <<- counts["image_qual"] + nrow(data)

      # filter for at least 8 pixels
      data <- data[get(pCount_column) >= min_no_pix]
      counts["valid_thresh"] <<- counts["valid_thresh"] + nrow(data)

      # round optical data to the precision of the sensor's radiometric 
      # resolution (see optical_digits). This is done before the 
      # nir/swir filter so that the filter acts on the values that are 
      # published, and users do not see values that break the rule 
      # because of rounding
      cols_to_round <- names(data) %>% 
        .[startsWith(., "med") | startsWith(., "mean") | startsWith(., "sd")] %>% 
        .[!grepl("SurfaceTemp", .)]
      data[, (cols_to_round) := round(.SD, optical_digits), .SDcols = cols_to_round]

      # filter for nir/swir thresholds
      data <- data[med_Nir < ir_threshold | (med_Swir1 < ir_threshold & med_Swir2 < ir_threshold)]
      counts["ir_glint_thresh"] <<- counts["ir_glint_thresh"] + nrow(data)

      # flag thermal < 273.15 (below freezing), recode only temp
      ## flag_temp_min: 0 = valid data, 1 = no data available, 
      ##                2 = recoded for below temp threshold
      data[, flag_temp_min := fifelse(is.na(med_SurfaceTemp), 1, 
                                      fifelse(med_SurfaceTemp < thermal_threshold, 2, 0))]

      # flag thermal > 313.15 (above 40 deg C), recode only temp
      ## flag_temp_max: 0 = valid data, 1 = no data available, 
      ##                2 = recoded for above temp threshold
      data[, flag_temp_max := fifelse(is.na(med_SurfaceTemp), 1, 
                                      fifelse(med_SurfaceTemp > thermal_maximum, 2, 0))]

      # recode temp data based on flags
      # columns to modify
      cols <- grep("surfacetemp", names(data), ignore.case = TRUE, value = TRUE)
      # in-place update
      data[(flag_temp_min == 2 | flag_temp_max == 2), (cols) := NA]

      # round thermal data to 2 decimals
      thermal_cols <- names(data) %>% 
        .[grepl("SurfaceTemp", .)]
      data[, (thermal_cols) := round(.SD, 2), .SDcols = thermal_cols]

      # round proportions (prop_clouds, prop_hillShadow) to 4
      # decimals. These describe fewer than ~60 pixels, so the
      # smallest non-zero value is ~0.02 and 4 decimals is
      # more than enough
      prop_cols <- names(data) %>%
        .[startsWith(., "prop_")]
      data[, (prop_cols) := round(.SD, 4), .SDcols = prop_cols]

      # round mean_hillShade to 2 decimals. It is a mean of
      # integer hillshade values (0-255) over fewer than ~60
      # pixels, so distinct means differ by at least ~0.02
      data[, mean_hillShade := round(mean_hillShade, 2)]

      # pixel counts and flags are whole numbers, store them as
      # integers (they are read in from the csvs as numeric)
      int_cols <- names(data) %>%
        .[startsWith(., "pCount_") | startsWith(., "flag_")]
      data[, (int_cols) := lapply(.SD, as.integer), .SDcols = int_cols]

      data
    }
    
    out_fp <- file.path(out_dir,
                        paste0("lakeSR_",
                               str_replace(mission_info$mission_names, " ", ""),
                               "_", dswe, "_",
                               qa_identifier, ".feather"))
    
    stream_chunks_to_feather(chain_arrow_chunks(mission_files, 
                                                \(tbl, fp) format_qa_chunk(qa_chunk(tbl, fp), fp)),
                             out_fp)
    
    
    # make/save row drop summary ----------------------------------------------
    
    if (document_drops) {
      # row summary of filtered data
      row_summary <- tibble(name = names(counts), value = unname(counts))
      
      drop_reason <- tibble(all_data = "unfiltered Landsat data",
                            image_qual = "filtered for optical image quality >= 8",
                            valid_thresh = sprintf("minimum number of pixels threshold (%s) met", min_no_pix),
                            ir_glint_thresh = sprintf("NIR/SWIR threshold (%s) met", ir_threshold)) %>% 
        pivot_longer(cols = all_data:ir_glint_thresh,
                     values_to = "reason") 
      
      drops <- full_join(row_summary, drop_reason) %>% 
        mutate(name = factor(name, levels = c("ir_glint_thresh",
                                              "valid_thresh",
                                              "image_qual",
                                              "all_data")),
               lab = paste0(reason, ": ", format(value, big.mark = ","), " records"))
      
      drops_plot <- ggplot(drops) +
        geom_bar(aes(x = name, y = value, fill = name),
                 stat = "identity")  +
        geom_text_repel(aes(x = name, y = 0.1, label = lab),
                        bg.color = "white", bg.r = 0.15, size = 2.5,
                        point.size = NA,
                        xlim = c(-Inf, Inf),
                        ylim =  c(-Inf, Inf),
                        nudge_y = max(drops$value) * 0.01,
                        hjust = "left") +
        labs(title = paste0("Summary of lakeSR ", paste(mission_info$mission_names, toupper(dswe), sep = " "), " data QA records"), 
             x = NULL, y = NULL) +
        scale_fill_manual(values = viridis(n = nrow(drops),
                                           direction = -1)) +
        scale_x_discrete(drop = F) +
        coord_flip() +
        theme_bw() +
        theme(axis.text.x = element_blank(),
              axis.text.y = element_blank(),
              plot.title = element_text(size = 12, face = "bold", hjust = 0.5), 
              legend.position = "none")
      
      plot_fn <- paste0(mission_info$mission_id, "_", dswe, "_drop_summary.png")
      
      ggsave(plot = drops_plot, 
             filename = file.path("d_qa_filter_sort/out", plot_fn), 
             dpi = 300, width = 6, height = 3, units = "in")
    }
    
    return(out_fp)
    
  } else {
    
    warning(sprintf("No files resulted when filtered by %s and %s. You should confirm this is an intended result.", 
                    mission_info$mission_id, 
                    dswe), 
            call. = TRUE)
    return(NULL)
    
  }
  
}
