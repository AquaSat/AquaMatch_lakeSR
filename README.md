# AquaMatch_lakeSR

Repository to acquire, collate, and baseline QAQC Landsat Collection 2 Surface 
Reflectance Product for all lakes/reservoirs/impoundments \>1ha in the United States
and Territories. This workflow is part of the [AquaMatch data products](https://github.com/AquaSat), 
an updated version of [AquaSat](https://agupubs.onlinelibrary.wiley.com/doi/10.1029/2019WR024883) 
with more robust QAQC measures, added documentation, and modularity. 

If you do not need to re-run any portion of this workflow, please refer to the 
[AquaMatchr](https://github.com/AquaSat/AquaMatchr) package for streamlined data 
access and functionality across the suite of AquaMatch data products.

The code in this repository is covered by the MIT use license. We request that 
all downstream uses of this work be available to the public when possible.

Repository contact: B Steele (b dot steele at colostate dot edu)


## Running the Pipeline

All users should use the `run_targets.Rmd` script to run this
pipeline. This script checksimportant configuration and authentication 
settings necessary to successfully run the pipeline. 


## Configuration and Computing Resources

### Configuration settings

Five on/off settings in the general configuration file (`config.yml`) determine
whether each {targets} group runs completely, downloads existing files from 
Google Drive, or is skipped:

| Setting | TRUE | FALSE |
|---|---|---|
| `calculate_centers` | -a- calculates centers from NHD Best Resolution | -a- downloads the centers for `centers_version` |
| `run_GEE` | -b- runs the GEE pull; -c- downloads the raw GEE files and collates them | -b- downloads the GEE configuration; -c- downloads the collated files for `collated_version` if `run_QA` is TRUE |
| `run_QA` | -d- runs the QA steps locally | -d- downloads the lakeSR files and metadata exports for `qa_version` |
| `share_to_Drive` | outputs of the groups that run are sent to Drive and their Drive ids are saved in this repository; -d- also creates the sorted .csv files for the EDI data release | nothing is sent to Drive (beyond the GEE exports) |
| `update_bookdown` | -y- and -z- run | -y- and -z- are skipped |

The -e- group always runs. If every setting is FALSE (as in the 'default' 
configuration), the pipeline only downloads the published lakeSR files and 
recalculates the handoff coefficients; the 
[AquaMatchr](https://github.com/AquaSat/AquaMatchr) package provides both, so 
`run_targets.Rmd` points you there and asks whether to continue. Some combinations of configs are not allowed, and the pipeline
stops with an explanation if they are used: `calculate_centers` requires 
`run_GEE` (new centers change every `lakeSR_id`), and `run_GEE` and 
`update_bookdown` each require `run_QA` (new GEE data must be QA'd locally, and
the bookdown uses figures from the QA steps). `share_to_Drive` is intended for 
ROSSyndicate admin updates (the `admin_update` configuration), but can be used
if you'd rather store files in Google Drive in addition to having a version of the
files locally on your computer.

Before running the pipeline, `run_targets.Rmd` checks whether any group that 
your configuration runs would write files under a version label that is already
published (`centers_version`, the GEE `run_date`, or `qa_version`, listed in the
Drive id files in this repository) and asks whether to continue 
(`check_version_reuse()` in `src/`). With `share_to_Drive` set to TRUE, 
continuing overwrites the published files on Google Drive. This check only runs
from `run_targets.Rmd`, not when `tar_make()` is called directly.

### Hardware

All processing times quoted in this README are based on the use of 11 cores 
(`parallel::detectCores() - 1` {crew} workers) on a MacBook Pro (Apple M2 Max, 
12 cores) with 64 GB memory. The collation and QA steps read and write data in 
chunks, so memory use does not grow with the size of the files: each collation
worker used up to ~3 GB (one raw GEE file is read ~64 MB at a time, and up to
500,000 rows per collated file are held until written), and the QA steps, which
run one mission and DSWE type at a time, used up to ~7.5 GB (Landsat 9). The 
pipeline has not been tested on computers with less memory. The collation and 
sorting steps run in parallel on all workers, so on computers with less memory,
you may need to reduce the number of workers in `_targets.R` manually.

### Earth Engine compute (EECU)

The run time of the GEE pull (-b-) depends mostly on Earth Engine's compute 
quota, not on your computer. Since April 2026, each noncommercial Google Cloud
project has a monthly allowance of Earth Engine compute (EECU-hours) set by its
[noncommercial quota tier](https://developers.google.com/earth-engine/guides/noncommercial_tiers).
Once a project has used its allowance, its tasks keep running, but in 
restricted mode (fewer workers and fewer tasks at a time), until the allowance
resets on the first of the month.

The v2026-10-29 GEE run used a project in the Partner tier (the highest 
noncommercial tier, by application) and still took about a month because of
the quota limits. The 2025-02-12 GEE run, before the quota tiers, took 7-10 
days. The pull is written to limit EECU use (one export for all DSWE variants
and spatially compact chunks of locations; see 
`bookdown/05-lakeSR_LS_C2_SRST.Rmd`), but a full run will likely take at least
a month, and longer for projects in the Contributor (1,000 EECU-hours per 
month) or Community (150 EECU-hours per month) tiers.

### Storage

File sizes below are from the v2026-10-29 GEE run and v2026-10-29 QA version.
The intermediary collated files are zstd-compressed .parquet files, which are ~36% smaller
than the lz4-compressed .feather files used before v2026-10-29, with no change
to the data. The final lakeSR files are delivered as .feather files, as published in the initial EDI data
release. No intermediate files are kept: the -c- group downloads the raw GEE 
files one at a time and deletes each once its rows are collated, and the -d-
group writes the QA'd data straight into the final lakeSR files.

| Files | Size | Local folder | On Google Drive |
|---|---|---|---|
| Raw GEE exports | 303 GB (3,532 .csv files) | `c_collate_Landsat_data/down/{run_date}/`, one file per collation worker at a time (up to 1.4 GB each), deleted once collated | always, when GEE is run (GEE exports to Drive) |
| Collated files | ~68 GB (102 .parquet files; estimated from test collations, was 106 GB as .feather files) | `c_collate_Landsat_data/mid/{run_date}/` | `share_to_Drive`; ids in `c_collate_Landsat_data/out/` |
| lakeSR files | 29 GB (10 .feather files) | `d_qa_filter_sort/out/{qa_version}/` | `share_to_Drive`; ids in `d_qa_filter_sort/out/` |
| Metadata exports | 110 MB (2 .csv files) | `d_qa_filter_sort/sort/{qa_version}/` | `share_to_Drive`; ids in `d_qa_filter_sort/out/` |
| Sorted .csv files (EDI release) | 78 GB (136 files) | `d_qa_filter_sort/sort/{qa_version}/` | no (made only if `share_to_Drive`) |
| Centers, GEE configuration, handoffs | < 1 GB | group `out/` folders | `share_to_Drive` (centers and GEE configuration); ids in `a_Calculate_Centers/out/poi_flagged_drive_ids_v{centers_version}.csv` and `b_pull_Landsat_SRST_poi/out/yml_drive_ids_v{run_date}.csv` |

Storage needed for common uses of the pipeline:

| Use | Settings | Google Drive | Local disk | Approximate time |
|---|---|---|---|---|
| Use the published data, change the handoffs (-e-) | all FALSE (`default`) | none | ~30 GB (lakeSR files and metadata exports) | download time + ~45 min |
| Change the QA steps (-d-) | `run_QA` | none | ~100 GB (collated files ~68 GB, lakeSR files 29 GB) | download time + ~1 h (-d-) + ~45 min (-e-) |
| Re-run GEE (with new centers, add `calculate_centers`) | `run_GEE`, `run_QA` | ~303 GB for the GEE exports | ~110 GB (collated files ~68 GB, lakeSR files 29 GB, and up to ~15 GB of raw files being collated) | ~1 month (GEE; see "Earth Engine compute" above) + download time (collation happens as the raw files download) + ~1 h (-d-) + ~45 min (-e-) |
| Admin update | all TRUE (`admin_update`) | ~400 GB per version (raw 303 GB, collated ~68 GB, lakeSR files 29 GB) | ~190 GB (adds the 78 GB of sorted .csv files) | as above + upload time (~1 h for the collated files, ~30 min for the lakeSR files) |

Download and upload times depend on your internet connection: for example, 
the 303 GB of raw GEE exports take ~1.5 h at 500 Mbps and ~7 h at 100 Mbps.

After you have run the QA steps (if `run_QA: TRUE` in config.yml), the collated files 
(`c_collate_Landsat_data/mid/`) can be deleted to save space. 


## Targets Architecture

The {targets} workflow defined in this repository acquires, collates, and performs 
baseline QAQC for Landsat Collection 2 Surface Reflectance data for non-intermittent 
lakes/reservoirs/impoundments greater than 1 hectare for Landsat 4 through 9 and
intermittent lakes/reservoirs/impoundments greater than 4 hectares. 
The architecture is broken up into grouped lists by function, those groups are 
listed below with a description of what each group does.


### a_Calculate_Centers

This {targets} list calculates the "Point of Inaccessibility", also known as the 
Chebyshev center, for all lakes/reservoirs greater than 1ha in surface area 
(4ha for intermittent lakes/reservoirs) in the USGS National Hydrography Dataset
(NHD) Best Resolution product using the `poi()` function in the {polylabelr} 
package. The NHD Best Resolution HUC4 GeoPackages are downloaded directly from 
The National Map. The list of files, with each file's last-modified date and 
ETag, is saved as a manifest (`a_Calculate_Centers/out/lakeSR_NHD_manifest_[centers_version].csv`)
to document the exact source data for each centers version. Each waterbody is 
assigned a `lakeSR_id` (HUC4 and a sequential number within the HUC4, assigned 
in order of the NHD permanent identifier).

*Timing Note*
This group of targets downloads ~40 GB of NHD files (each HU4 file is deleted 
once processed) and will take an hour or more to complete, depending on 
download speed and the number of cores available.

*Configuration Note*
This group is either run completely or pulled from exisiting files based on lakeSR 
general configuration file using the boolean `calculate_centers` setting. If set
to `FALSE` a version date must be provided in the `centers_version` setting. 
Additional guidance is provided in the README and general configuration file of
the lakeSR repository.


### b_pull_Landsat_SRST_poi

This {targets} group uses the configuration file
`b_pull_Landsat_SRST_poi/config_files/config_poi.yml` and the "Pole of
Inaccessibility" points created in the `a_Calculate_Centers` group to pull
Landsat Collection 2 Surface Reflectance and Surface Temperature using the
Google Earth Engine (GEE) API. In this group, we use the most conservative LS4-7
pixel filters, as we are applying these settings across such a large continuum
of time and space. This group ends with a branched target that sends tasks to
Google Earth engine by mapping over WRS2 path rows that intersect with the
points created in the `a_Calculate_Centers` group. 

*Timing Note*
This group of targets takes a very long time, running 2 minutes - 1 hour per path-row
branch in `b_eeRun_poi`. There are just under 800 path rows executed in this
target. Anecdotally speaking, processing time is often defined by the number of
queued tasks globally, so weekends and nights are often periods of quicker
processing than weekday during business hours. As written for data publication, 
the full run took about more than one month in 2026 because of Earth Engine's noncommercial
compute quota (7-10 days in 2025, before the quota tiers); see "Earth Engine 
compute (EECU)" above.

*Configuration Note*
This group is either run completely or pulled from exisiting files based on lakeSR 
general configuration file using the boolean `run_GEE` setting. If set
to `FALSE` a version date must be provided in the `collated_version` setting. 
Additional guidance is provided in the README and general configuration file of
the lakeSR repository.


### c_collate_Landsat_data

This {targets} list collates the data from the Google Earth Engine run 
orchestrated in the {targets} group "b_pull_Landsat_SRST_poi" and creates publicly-
available files for downstream use, storing a list of Drive ids in a .csv in the
`c_collate_Landsat_data/out/` folder. The collated files are zstd-compressed
.parquet files. The raw GEE files are downloaded one at a time, their rows are
added to the collated files, and each raw file is deleted once read, so the raw
files are never all on disk at once (`c_collate_Landsat_data/src/collate_csvs_from_drive.R`).

*Timing Note*
This group of targets takes about as long as downloading the raw GEE files 
(303 GB, ~1.5 h at 500 Mbps), since collation happens as they download; the 
largest collation branch (Landsat 4/5/7, WRS paths 010-029, 89 GB of raw files)
sets the run time. In admin updates (`share_to_Drive`), uploading the collated
files (~68 GB) takes another ~1 h. Re-running the collation targets downloads 
the raw files again. See "Storage" above for storage requirements.

*Configuration Note*
This group is either run completely or pulled from exisiting files based on lakeSR 
general configuration file using the boolean `run_GEE` setting. If set
to `FALSE` a version date must be provided in the `collated_version` setting,
and the collated files are downloaded only if `run_QA` is TRUE (otherwise the
-d- group downloads the lakeSR files, and the collated files are not needed). 
Additional guidance is provided in the README and general configuration file of
the lakeSR repository.


### d_qa_filter_sort

This {targets} list applies some rudimentary QA to the Landsat stacks and saves
them as one lakeSR feather file per mission and DSWE type and as scene-level 
metadata exports. If `run_QA` is set to TRUE, the QA steps are run locally on 
the collated files from the -c- group, and the QA'd data are streamed straight
into the lakeSR files (~1 h). If set to FALSE, no QA is run and the lakeSR 
files and metadata exports for `qa_version` are downloaded from Drive.

In admin updates (`share_to_Drive` set to TRUE), the workflow also creates 
sorted .csv files from the lakeSR files (LS 4/9 are complete .csv files, LS 578
are broken up by HUC2 for memory and space considerations; ~10 min), which are
archived in the EDI data release but not sent to Drive, and sends the dated 
lakeSR files and metadata exports to Google Drive, saving Drive file 
information in the `d_qa_filter_sort/out/` folder.


### e_caclculate_handoffs

This {targets} group creates "matched" data for two different 'intermission 
handoff' methods that standardize the SR values relative to LS7
and to LS8. Handoffs are visualized and are saved as tables for use downstream in
this group. Corrections are calculated for all neighboring missions, even if not explicitly
used downstream (e.g. LS 4/5 and LS 8/9).


### y_siteSR_targets

This {targets} group pulls information from the siteSR workflow to use in the 
Bookdown. If the configuration setting `update_bookown` is set to FALSE, this 
list will be empty.


### z_render_bookdown

This {targets} group tracks chapters of the bookdown for changes and renders
the bookdown. If the configuration setting `update_bookown` is set to FALSE, this 
list will be empty.

## Note

Landsat remote sensing images used in analyses courtesy of the United States 
Geological Survey. Any use of trade, firm, or product names is for descriptive 
purposes only and does not imply endorsement by the U.S. Government.

## Disclaimer

Unless otherwise stated, all data, metadata and related materials are considered 
to satisfy the quality standards relative to the purpose for which the data were 
collected. Although these data and associated metadata have been reviewed for 
accuracy and completeness and approved for release by the U.S. Geological Survey 
(USGS), no warranty expressed or implied is made regarding the display or utility 
of the data for other purposes, nor on all computer systems, nor shall the act of 
distribution constitute any such warranty.
