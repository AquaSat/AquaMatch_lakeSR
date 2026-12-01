# Changelog

All notable changes to this repository are documented in this file. Releases
are tagged by date (`vYYYY-MM-DD`) rather than semantic version, matching this
repo's [GitHub releases](https://github.com/AquaSat/AquaMatch_lakeSR/releases).

## [Unreleased]

Entries are grouped by type of change, then by pipeline group (-a- locations,
-b- GEE pull, -c- collation, -d- QA and export, -e- handoffs), followed by
changes that apply to the whole pipeline and to the bookdown.

### Added

#### Whole pipeline
- **Check for reuse of published version labels before running the
  pipeline** (`src/check_version_reuse.R`, `run_targets.Rmd`): for each group
  the configuration runs, checks whether its version label
  (`centers_version`, the GEE `run_date`, `qa_version`) is already listed in
  the Drive id files in this repository, lists any that are, and asks whether
  to continue; `tar_make()` in `run_targets.Rmd` only runs if none are reused
  or you answer yes. With `share_to_Drive: TRUE`, continuing overwrites the
  published files on Google Drive.

### Changed

#### Locations (-a-)
- **New lakeSR locations version (`lakeSR_poi_with_flags_2026-10-20.csv`),
  NHD Best Resolution for all waterbodies** (`a_Calculate_Centers.R`,
  `a_Calculate_Centers/src/`): CONUS waterbodies were previously from
  NHDPlusV2 (via {nhdplusTools}) and only HUC2s 19-22 from NHD Best
  Resolution. All HUC4s now come from the NHD Best Resolution HU4 GeoPackages
  on The National Map, which increases the number of waterbodies from 729,941
  to 1,102,446. All `nhd_id` values are now NHD permanent identifiers from the 
  HD Best Resolution, so the `nhd_source` column was removed.
  - **All `lakeSR_id` values changed.** Within each HUC4, `lakeSR_id` is now
    assigned in order of NHD permanent identifier, so ids are reproducible from
    the source data. Ids from the 2025-02-12 locations do not refer to the same
    waterbodies; use `nhd_id` to link between versions where possible.
  - Waterbodies that cross HUC4 boundaries are kept once (previously 248
    NHDPlusV2 COMIDs appeared under two `lakeSR_id`s), assigned to the HUC4
    matching their reach code, otherwise the lowest HUC4.
  - The list of HUC4s now comes from the GeoPackages available on The National
    Map (replacing the {tigris} state boundaries and `nhdplusTools::get_huc()`
    lookup) and is saved as `lakeSR_NHD_manifest_2026-10-20.csv` with each
    file's last-modified date and ETag. Downloads are checked against the
    manifest. In the Great Lakes, HUC4 0415 is replaced by 0416-0433 in the NHD
    Best Resolution HUC4s.
  - Dropped `nhdplusTools` and `rmapshaper` as dependencies of the centers
    targets; added `curl` and `xml2`.

#### GEE pull (-b-)
- **One GEE site export for all DSWE variants**
  (`b_pull_Landsat_SRST_poi/py/run_GEE_per_pathrow.py`): the DSWE1, DSWE1a,
  and DSWE3 summaries were sent as separate tasks, each repeating all of the
  per-image processing (masks, hillshade, hillshadow, DSWE). The
  `ref_pull_457_*` and `ref_pull_89_*` functions are replaced by
  `ref_pull_combined`, which does the shared processing once per image and
  summarizes every configured variant in one `reduceRegions` call, so each
  mission group and chunk is one task (`..._SRST_DSWEcombo1-1a_...csv`, with
  variant columns prefixed `DSWE1__`, `DSWE1a__`, etc.). For the same site
  order and hillshadow settings, the output is identical to the per-variant
  exports. In a test of four path-rows, this and the spatial sort below
  (before the hillshadow neighborhood change under Fixed) used 65% of the EECU
  of the per-variant pull (53-88% per path-row).
- **Locations are sorted spatially before chunking** (`sort_spatially` in
  `run_GEE_per_pathrow.py`): path-rows with more than 5,000 locations are sent
  in 5,000-location chunks, and chunks taken in file order often spanned most
  of the path-row, so the same image tiles were processed for several chunks.
  Locations are now ordered along a Hilbert curve before chunking, so chunks
  are spatially compact (in the 127 path-rows with more than one chunk, the
  image tiles processed drop from ~1.30x to ~1.07x of those needed). This
  only changes which chunk a location is in.
- `run_GEE_per_pathrow.py`: consolidated `add_realistic_mask_457` and the
  unused `add_realistic_mask_89` into a single `add_realistic_mask`. All
  missions were already using the Landsat 4-7 version, so the Landsat 8/9
  Aerosol band has never been screened for unrealistic values; there is no
  change to the data. `bookdown/05-lakeSR_LS_C2_SRST.Rmd` now documents this
  and states that Aerosol band summaries are for diagnostic use only
  ([Maciel et al. 2023](https://doi.org/10.1002/lol2.10344)).
- `run_GEE_per_pathrow.py`: corrected code comments and docstrings that did not
  match the code (cloud mask values, algae threshold, `add_opac_mask` missions,
  stale line numbers in the header). No change to the data.
- `python/pySetup.R`: rewritten so a missing or empty `env/` is actually
  (re)built (the previous `tryCatch` install branches could never run).
  Updated to Python 3.12 and current `earthengine-api`/`pandas`/`numpy`/`pyyaml`
  (versions pinned in `py_versions`); dropped the unused `pyreadr`.

#### Collation (-c-)
- **The raw GEE files are downloaded, split, and collated one at a time**
  (`c_collate_Landsat_data.R`,
  `c_collate_Landsat_data/src/collate_csvs_from_drive.R`): the
  `c_download_files`, `c_split_combined_files`, and `c_data_segments` targets
  (and `download_csvs_from_drive.R` and `split_combined_dswe.R`) are replaced
  by `collate_metadata_from_drive()` (`c_make_collated_metadata`, one branch
  per mission group) and `collate_sites_from_drive()`
  (`c_make_collated_point_files`, one branch per mission group and first two
  digits of the WRS path, collating both DSWE variants from one read of each
  file). Each raw file is downloaded, its rows are added to the collated
  files, and it is deleted, so the raw files (303 GB for v2026-10-29) and the
  per-variant split files (about as large) are never on disk; peak local
  storage for a GEE run is ~110 GB instead of ~770 GB. Downloads are checked
  as described under Fixed (size on Drive, up to 3 attempts, most recent file
  kept when names are duplicated), empty files on Drive are skipped with a
  warning, and collation stops if a file's columns differ from the other
  files'. Site files are read ~64 MB at a time (peak memory ~2.7 GB per worker
  for the largest, 1.4 GB raw file). Re-running the collation targets
  downloads the raw files again (previously, the download targets were up to
  date even if the raw files had been deleted). Checked against the
  v2026-10-29 collated files for LS457 and LS89 WRS paths 000-009, LS457
  paths 050-059, the largest raw file, and the LS89 metadata: same rows,
  columns, types, and values (and row order, for the metadata; row order
  within the site files may differ from earlier versions). `c_collated_files`
  now lists the files returned by the collation targets.
- **Combined site files are split by DSWE variant during collation**
  (`collate_sites_from_drive()` in
  `c_collate_Landsat_data/src/collate_csvs_from_drive.R`): for each DSWE
  variant, the shared columns and the variant's columns (without the
  `DSWE1a__` prefix) are kept, in export order, and site-scenes without a
  summary for the variant are dropped, in the format of the previous
  per-variant exports. The `source` column holds the name of the per-variant
  file (`..._SRST_DSWE1_...csv`, `..._SRST_DSWE1a_...csv`), and values are
  read by the same Arrow .csv reader as before.
- **The collated files are Parquet files** (`c_collate_Landsat_data.R`,
  `c_collate_Landsat_data/src/collate_csvs_from_drive.R`, `d_qa_filter_sort.R`,
  `d_qa_filter_sort/src/`, `src/read_arrow_file.R`): the collated files (-c-)
  are now zstd-compressed Parquet files, locally and on Drive, written in
  row groups of 500,000 rows. They are ~36% smaller than the lz4-compressed
  feather files of earlier versions (v2026-10-29: ~68 GB instead of 106 GB,
  estimated from test collations), with identical data. The lakeSR files (-d-)
  are still feather files, locally, on Drive, and in the EDI data release.
  The -d- QA steps and metadata exports read Parquet or feather collated files
  (`read_arrow_file()`, `arrow_chunks()`), so collated versions published as
  feather files can still be used. The download branches list the downloaded
  files by the names in the Drive id files rather than by listing the folder,
  so locally-made files for the same version are not also used, and
  `d_metadata_files` now comes from `c_collated_files`. The lakeSR file
  targets no longer say "feather": `d_lakeSR_files`,
  `d_check_Drive_lakeSR_folder`, `d_send_lakeSR_files_to_Drive`,
  `d_save_lakeSR_drive_info`, and `d_retrieve_lakeSR_files` (were
  `d_lakeSR_feather_files`, `d_check_Drive_feather_folder`,
  `d_send_feather_files_to_Drive`, `d_save_feather_drive_info`, and
  `d_retrieve_feather_files`); their Drive folder and id file names are
  unchanged.
- **Collated files are only downloaded when the QA steps are run locally**
  (`c_collate_Landsat_data.R`): with `run_GEE: FALSE`, the -c- group
  previously downloaded the collated files for `collated_version` (106 GB for
  v2026-10-29) in every configuration, although only the -d- QA steps use
  them. They are now downloaded only if `run_QA` is TRUE, so the `default`
  configuration needs ~30 GB of local storage instead of ~135 GB.
  `c_dswe_types` is still defined in every configuration (it is used by the
  -d- and -e- groups).

#### QA and export (-d-)
- **QA'd data are written straight into the lakeSR files**
  (`d_qa_filter_sort.R`, `d_qa_filter_sort/src/`, `z_render_bookdown.R`):
  `qa_and_document_LS()` now streams the QA'd data through
  `format_qa_chunk()` into the lakeSR feather file for each mission and DSWE
  type and returns its path (target `d_lakeSR_files`; `out_dir` replaces
  `out_path`), so the QA'd files (27 GB for v2026-10-20,
  `d_qa_filter_sort/qa/`), `d_qa_Landsat_files`,
  `d_qa_Landsat_file_paths`, and `make_lakeSR_feather()` are no longer used.
  In admin updates, the sorted .csv files are made from the lakeSR files
  (`sort_qa_Landsat_data(lakeSR_files = ...)`, filtering by the `huc2`
  column). Checked against the previous two steps for Landsat 4 and Landsat 9
  DSWE1: identical lakeSR files (including row order), byte-identical .csv
  files, and identical drop figures. `stream_feather_chunks.R` is renamed
  `stream_arrow_chunks.R` (`arrow_chunks()`, `chain_arrow_chunks()`).
- **Collation and QA stream data instead of loading whole files**
  (`c_collate_Landsat_data/src/collate_csvs_from_drive.R`,
  `d_qa_filter_sort/src/`, `d_qa_filter_sort.R`): site CSVs are collated a
  block of rows at a time (see above), and the -d- QA and sort steps read the
  collated files and lakeSR files a chunk of rows at a time (new helpers in
  `d_qa_filter_sort/src/stream_arrow_chunks.R`). For a 1 GB collated Landsat 7
  chunk, peak memory for QA dropped from ~16 GB to ~4 GB. The sorted .csv
  files are unchanged. The `lakeSR_*.feather` files are now written as part of
  the QA step (see above) rather than from the sorted .csv files, so `huc2` is
  text (`"01"`) rather than integer and rows are in collated file order rather
  than grouped by HUC2.
- **`prop_clouds` and `prop_hillShadow` are rounded to 4 decimals,
  `mean_hillShade` to 2 decimals, and `pCount_*` and `flag_*` columns are
  stored as integers** (`d_qa_filter_sort/src/qa_and_document_LS.R`):
  proportions describe at most ~50 pixels (smallest non-zero value ~0.02), so
  4 decimals keeps every distinct value; `mean_hillShade` is a mean of integer
  hillshade values (0-255) over the same pixels, so distinct means differ by at
  least ~0.02. All were previously unrounded.
- **Metadata exports and sorted .csv files are saved in a folder for each QA
  version** (`d_qa_filter_sort.R`,
  `d_qa_filter_sort/src/sort_qa_Landsat_data.R`,
  `d_qa_filter_sort/src/prep_LS_metadata_for_export.R`,
  `e_calculate_handoffs/src/`, `bookdown/07-intermission_handoffs.Rmd`): files
  are now written to `d_qa_filter_sort/sort/{qa_version}/` instead of
  directly in `d_qa_filter_sort/sort/`, matching the lakeSR files in
  `d_qa_filter_sort/out/{qa_version}/`, and the -e- group and the
  bookdown read the metadata exports from there. File names are unchanged.
  `sort_qa_Landsat_data()` has a new `out_dir` argument. Files from earlier
  runs directly in `d_qa_filter_sort/sort/`, and the QA'd files in
  `d_qa_filter_sort/qa/` (see above), are no longer read and can be deleted.
- **Sorted .csv files are no longer sent to Drive and are only made in admin
  updates** (`d_qa_filter_sort.R`): the per-mission/HUC2 .csv files are
  written to `d_qa_filter_sort/sort/{qa_version}/` only when `share_to_Drive`
  is TRUE (they are archived in the EDI data release), and only the
  `lakeSR_*.feather` files and the scene-level metadata exports go to Drive.
  This removes ~78 GB per QA version from Drive and from non-admin local
  disks. The metadata exports now have their own Drive folder
  (`QA_metadata_v{qa_version}`) and id file
  (`d_qa_filter_sort/out/Landsat_metadata_export_drive_ids_v{qa_version}.csv`;
  the 2025-06-04 file was made from the metadata rows of the existing sorted
  id file). With `run_QA: FALSE`, only the metadata exports and the feather
  files are downloaded (previously the sorted .csv files were downloaded too,
  but nothing used them).

#### Whole pipeline
- **`update_and_share` is replaced by `run_QA` and `share_to_Drive`**
  (`config.yml`, `_targets.R`, `src/check_lakeSR_config.R`, all group files):
  running the QA steps locally no longer requires sending files to Google
  Drive. `run_QA` runs the -d- QA steps locally (or, if FALSE, downloads the
  QA'd files for `qa_version`); `share_to_Drive` sends the outputs of the
  groups that run to Drive and saves their Drive ids (centers in -a-, GEE
  configuration in -b-, collated files in -c-, lakeSR files and metadata
  exports in -d-), and is intended for admin updates only. `run_GEE` and
  `update_bookdown` now require `run_QA` rather than `update_and_share`, so
  non-admin users can re-run any part of the pipeline with no Drive storage
  beyond the GEE exports. The configuration checks now run when the pipeline
  is defined, check that all on/off settings are TRUE or FALSE, and stop with
  an explanation if `update_and_share` is still in `config.yml`. The README
  documents the settings, hardware, and Google Drive and local storage needed
  for common uses of the pipeline.
- **The centers and GEE configuration Drive id files are named by version**
  (`a_Calculate_Centers.R`, `b_pull_Landsat_SRST_poi.R`): like the -c- and
  -d- id files, they are now
  `a_Calculate_Centers/out/poi_flagged_drive_ids_v{centers_version}.csv` and
  `b_pull_Landsat_SRST_poi/out/yml_drive_ids_v{run_date}.csv` (GEE
  `run_date`; read using `collated_version` when `run_GEE` is FALSE).
  Previously each admin update overwrote a single file, so the ids of earlier
  versions were dropped. The existing centers id file is now
  `poi_flagged_drive_ids_v2026-10-20.csv`; the GEE configuration id file for
  the 2026-10-29 GEE run is created in the next admin update. `.gitignore`
  now allows every version of the id files (the feather id file was only
  allowed for v2025-06-04, under a misspelled path, so new versions would not
  have been committed).
- **Feather files are read and written with `read_ipc_file()` and
  `write_ipc_file()`** (`e_calculate_handoffs/src/`, `d_qa_filter_sort/src/`,
  `src/`, `bookdown/07-intermission_handoffs.Rmd`): `read_feather()` is
  deprecated and `write_feather()` superseded in {arrow} (warnings as of
  26.0.1). The files are the same format (byte-identical output in tests).
  This also fixes the unused `.feather` option of `export_single_target()`,
  which passed `path` (not an argument of `write_feather()`).

#### Bookdown
- Chapters 1-2 updated to describe the new locations workflow and file names.
- `bookdown/05-lakeSR_LS_C2_SRST.Rmd`: the cloud mask is documented as using
  `QA_PIXEL` (not `CLOUD_QA`) with the bits used; the sun glint mask is
  documented as excluding the Landsat 8/9 Aerosol band; function names
  corrected (`add_cf_mask`, `add_sun_glint_mask`). The diagnostic columns
  section now includes a diagram of how the masks are layered and where each
  diagnostic column is tallied.
- `bookdown/05-lakeSR_LS_C2_SRST.Rmd`: documents the hillshadow neighborhood
  size, the combined DSWE export, the spatial sort, and the Earth Engine
  compute (EECU) quota (also in the README); corrected the
  description of the DEM extent used for hillshadow (the WRS-2 path-row
  buffered by 3,000 m, not 3,000 m around each location). The
  `bookdown/01-Background.Rmd` file tree lists the current lakeSR `src/`
  files.

### Removed
- All release v2026-01-28 Drive ID files, as all files have been pulled from
  Drive and archived on the ROSSyndicate SharePoint site.

### Fixed

#### Locations (-a-)
- **Distance to shore and shoreline flags were wrong for Alaska and Hawaii**
  (`a_Calculate_Centers/src/calculate_bestres_centers.R`): the UTM EPSG code
  was built as `paste0("EPSG:326", zone)`, so UTM zones 1-9 (all of Alaska and
  Hawaii) were projected to EPSG:3261-3269, which are not UTM zones. POI
  locations were unaffected (they were transformed back through the same
  CRS; median shift in the new run is < 1 cm), but `poi_dist_m` was
  overestimated 10-30x in HUC2 19 and ~3x in HUC2 20. As a result, 0% of
  Alaska and 44% of Hawaii waterbodies were flagged by
  `flag_optical_shoreline` in the 2025-02-12 locations, versus 92% and 93% in
  the 2026-10-20 locations. The EPSG code is now `32600 + zone` (`32700 + zone`
  in the southern hemisphere). Puerto Rico and the Pacific territories (zones
  19, 20, 55) were not affected.
  - The same UTM EPSG error was in the path-row containment check
    (`b_pull_Landsat_SRST_poi/src/check_if_fully_within_pr.R`), so for Alaska
    and Hawaii path-rows the site buffer was drawn in the wrong CRS when
    checking whether it was fully within the path-row. This is now fixed (e.g.
    path-row 056019 gains one site).
- **POI ignored islands and could join polygon parts** (new
  `a_Calculate_Centers/src/calculate_poi.R`): all rings of a polygon were
  passed to `polylabelr::poi()` as a single ring, so island shorelines were
  not counted as shore, and multi-part polygons were joined into one shape.
  Each polygon part is now passed with its islands as holes, the part with the
  greatest distance to shore is kept, and each POI is checked to be within its
  own polygon (falling back to `sf::st_point_on_surface()` with a warning
  otherwise; no waterbodies in the 2026-10-20 locations needed the fallback).

#### GEE pull (-b-)
- **Landsat 8/9 aerosol mask was inverted** (`b_pull_Landsat_SRST_poi/py/run_GEE_per_pathrow.py`,
  AquaSat/AquaMatch_siteSR#47, #66): `add_sr_aero_mask` returns 1 for
  climatology/low aerosol, but the `ref_pull_89_*` functions took `.eq(0)` of
  it, so medium/high-aerosol pixels were *kept* and climatology/low pixels
  were masked. The `ref_pull_89_*` functions now take `.eq(1)`, so
  medium/high-aerosol pixels are masked as documented. `pCount_high_aero`
  was inverted in the same way and now counts medium/high-aerosol pixels.
  All Landsat 8/9 summaries in previous releases are affected.
- **`prop_hillShadow` was inverted** (`b_pull_Landsat_SRST_poi/py/run_GEE_per_pathrow.py`):
  it was the mean of the `ee.Terrain.hillShadow` band (1 = illuminated), so it
  reported the proportion of the buffer that was *illuminated*, not shaded as
  documented. The band is now inverted before the reduction, so
  `prop_hillShadow` is the proportion of the buffer shaded by terrain. Values
  in previous releases equal 1 minus the documented value. This is a diagnostic
  tally only; masking of summarized pixels was not affected.
- **Hillshadow missed terrain shadows at low sun angles**
  (`calc_hill_shadows` in `b_pull_Landsat_SRST_poi/py/run_GEE_per_pathrow.py`):
  `ee.Terrain.hillShadow` was run with a neighborhood size of 30 pixels (~900 m
  at the 30 m reduction scale), which is shorter than the shadows cast by tall
  terrain at low sun. Whether those shadows were detected depended on how GEE
  split up the request (which sites were in the task and their order), so a
  site could be 0% or 93% shaded in the same scene. The neighborhood size is
  now 100 pixels (~3 km). In tests across seven scenes (sun elevation 16-62°,
  SE Alaska and Colorado), the share of sites more than 0.1 from a converged
  reference (neighborhood size 300-450) dropped from up to 33% to 0-10%;
  larger neighborhoods were not more accurate. This adds ~2% to the GEE
  compute. `prop_hillShadow`, and the pixel counts and summaries that use the
  hillshadow mask, are expected to change mostly at low sun in high-relief
  areas. Some dependence on how GEE splits the request remains (up to ~0.15
  in `prop_hillShadow` for a few sites per scene) at any neighborhood size.
- **`pCount_unreal_val` and `pCount_sun_glint` were always 0** (#58;
  `run_GEE_per_pathrow.py`): `add_realistic_mask` and `add_sun_glint_mask`
  applied `selfMask()`, so failing pixels were masked rather than 0 and could
  never be counted. `selfMask()` was removed (masking of summarized pixels is
  unchanged), and both tallies are now restricted to the DSWE water area for
  each product (DSWE1, DSWE1a, DSWE3) after the hillshade, cloud and
  opacity/aerosol masks. Both columns are documented in the bookdown
  diagnostic columns section.
- **`pCount_high_opac`, `pCount_high_aero` and `pCount_ir_glint` counted the
  whole buffer** (`run_GEE_per_pathrow.py`): for consistency with the other
  mask tallies, they are now restricted to the DSWE water area for each product
  after the hillshade and cloud masks (`pCount_ir_glint` also after the
  opacity/aerosol mask), and are documented in the bookdown diagnostic columns
  section. Values are not comparable to previous releases.
- **DSWE1a per-band `*_thresh` and `*_glint` tallies were always 0** (#57;
  `ref_pull_457_DSWE1a`, `ref_pull_89_DSWE1a`): these tallies were restricted
  to `d.eq(1).Or(alg.eq(1))`, but `alg` has the realistic value and sun glint
  masks applied, so pixels below -0.01 or at/above 0.2 were always hidden (and
  `*_ir_glint` was undercounted). The DSWE1a water area for the diagnostic
  tallies is now defined from the algal thresholds directly (`water_1a`).
  DSWE1 and DSWE3 tallies were not affected, and no summarized data change.
- **Chunked GEE pulls failed after the first 5,000 sites** (`csv_to_eeFeat` in
  `b_pull_Landsat_SRST_poi/py/run_GEE_per_pathrow.py`): a July 2025 change
  switched row lookup from label-based to positional (`df.iloc`) but kept the
  per-chunk index offsets, so any path-row with more than 5,000 locations (73
  path-rows) raised an `IndexError` on its second chunk. `csv_to_eeFeat` now
  iterates over every row of the chunk it is given, with no offsets. The
  2025-02-12 GEE run predates this change and is not affected.
- `run_GEE_per_pathrow.py`: the `cloud_filter` config setting is now honored;
  previously it was read but ignored, so the scene-level `CLOUD_COVER` filter
  always ran. The filter is now applied after the per-mission collections are
  merged. No data change with the lakeSR config (`cloud_filter: True`).

#### Collation (-c-)
- **Interrupted Drive downloads left empty or partial .csv files that were
  never re-downloaded** (`download_drive_csv()` in
  `c_collate_Landsat_data/src/collate_csvs_from_drive.R`):
  files were downloaded with `try(drive_download(..., overwrite = FALSE))`, so
  a download that was interrupted left a partial file that every later run
  skipped. In the v2026-10-29 download, 41 files were affected (22 empty, 19
  partial; 14 metadata and 27 combined-DSWE site files), so their data were
  missing or incomplete in the collated files. Files are now downloaded to a
  temporary name and renamed when complete, are retried up to 3 times, and
  collation stops if a file still does not match its size on Drive. When Drive
  has more than one file with the same name (re-exported path-rows), the most
  recent is used, and files that are empty on Drive are skipped with a
  warning.

#### QA and export (-d-)
- **Optical data rounding now follows radiometric resolution and is applied
  before the NIR/SWIR filter** (`d_qa_filter_sort/src/qa_and_document_LS.R`):
  the bookdown described rounding of 3 digits for Landsat 4-7, 4 for Landsat 8,
  and 5 for Landsat 9, but all optical data (`med_`, `mean_`, and `sd_` columns)
  were rounded to 3 decimals. This produced exactly 0 values for ~2-3% of
  Landsat 8/9 median Nir values in siteSR (versus <0.1% for Landsat 5/7), which
  breaks ratio-based band math. Optical data are now rounded to 3 decimals for
  Landsat 4/5/7 (8-bit TM/ETM+) and 4 decimals for Landsat 8/9 (12-bit OLI,
  14-bit OLI-2; the same precision is used for both because they are analyzed
  together). Thermal data remain rounded to 2 decimals for all missions, which
  overestimates the precision of Landsat 4/5/7 thermal data (8-bit; documented
  in the bookdown, along with a note on the resampling of thermal data to
  30 m). Rounding is now done before the NIR/SWIR threshold filter, so the
  filter is applied to the published values (previously, a few records with a
  median at 0.0996, for example, passed the filter and were published as 0.1).
  The rounding reflects radiometric resolution only, not the accuracy of the
  SR product. Landsat 8/9 optical values differ at the fourth decimal from
  previous releases. `bookdown/04-Landsat_C2_SRST.Rmd` and
  `06-post_hoc_qa.Rmd` document the rounding and the usable range of the
  Collection 2 integer counts.
- **Exported metadata was not filtered for image quality**
  (`d_qa_filter_sort/src/prep_LS_metadata_for_export.R`): the filter
  `data[image_qual_name >= 8]` compared the column name (text) to 8 and its
  result was not saved, so scenes with image quality < 8 were included in the
  `lakeSR_metadata_*_export_*.csv` files. Those scenes are now dropped
  (~3% of Landsat 4/5/7 scenes, <0.1% of Landsat 8/9 scenes); site data were
  already filtered for image quality in the QA step.

#### Handoffs (-e-)
- **Roy intermission handoff calculation** (`e_calculate_handoffs/src/get_matches.R`,
  `calculate_roy_handoff.R`): matched early/late-mission records shared
  unprefixed column names (`date`, `sat_id`, `source`, `prop_clouds`,
  `flag_temp_min/max`, `mission`) after the join, so filters and the
  surface-temperature NA check could silently operate on the wrong mission's
  data. All columns are now prefixed `early_`/`late_` at read-in, removing the
  ambiguity. Model x/y assignment was also corrected to consistently fit
  `sat_to ~ sat_corr`, so fitted coefficients apply forward without needing
  inversion downstream. This matches the original intent of the Roy handoff
  calculation and mirrors the application for the Gardner handoff
  calculation. This impacted 42 lines of the handoff csv file.
  - All DSWE1 Roy handoff coefficients and diagnostic figures were
    recalculated as a result; values differ from the previous release.
- **The -e- match and quantile targets could start before the metadata
  exports were written or downloaded** (`e_calculate_handoffs.R`):
  `get_matches()` and `get_quantile_values()` read the metadata exports by
  file path, but the targets did not depend on `d_Landsat_metadata_formatted`,
  so they could fail (or use an older copy of the file) and did not re-run
  when the exports changed. They now depend on it.
- **The handoff table could be named with the wrong GEE version**
  (`e_calculate_handoffs.R`, `z_render_bookdown.R`): the
  `lakeSR_collated_handoffs_GEEv{...}_QAv{...}.csv` file name (and the
  bookdown's `locs_run_date` parameter) used `collated_version` even when GEE
  was re-run, so the name only matched the data if `collated_version` was set
  to the new GEE `run_date`. They now use `d_gee_version_identifier`, which is
  the GEE `run_date` when `run_GEE` is TRUE and `collated_version` otherwise.

#### Whole pipeline
- **Re-running GEE and sharing outputs without re-calculating centers
  failed** (`a_Calculate_Centers.R`): the GEE configuration is sent to the
  Drive folder checked in `a_check_Drive_targets_folder`, but that target was
  only defined when `calculate_centers` was TRUE. It is now defined whenever
  `run_GEE` and `share_to_Drive` are both TRUE (its command is unchanged).

## [v2026-01-28] - 2026-01-28
"Finalized lakeSR codebase for publication." Minor changes not reflected in
the previous release: supervisor/USGS readthrough edits across bookdown
chapters 1-8, a reference update (closes #60), and small bookdown rendering
consistency fixes.

## [v2026-01-16] - 2026-01-16
"Updated lakeSR codebase for initial USGS release."

## [v2025-03-20] - 2025-03-20
"Pre-USGS review release." Version release for USGS review, March 2025.

[Unreleased]: https://github.com/AquaSat/AquaMatch_lakeSR/compare/v2026-01-28...HEAD
[v2026-01-28]: https://github.com/AquaSat/AquaMatch_lakeSR/releases/tag/v2026-01-28
[v2026-01-16]: https://github.com/AquaSat/AquaMatch_lakeSR/releases/tag/v2026-01-16
[v2025-03-20]: https://github.com/AquaSat/AquaMatch_lakeSR/releases/tag/v2025-03-20
