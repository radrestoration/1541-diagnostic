; Raw bytes are the first eight GCR bytes after sync. The first six decoded
; bytes are block ID, checksum, sector, track, disk ID 2, disk ID 1.
rpm_target_sector = DRV_PARAM
rpm_target_track  = DRV_PARAM+1
rpm_target_id2    = DRV_PARAM+2
rpm_target_id1    = DRV_PARAM+3
rpm_raw_header    = DRV_RESULT
rpm_decoded       = DRV_RESULT+8
rpm_header_status = DRV_RESULT+14
rpm_gcr_shift     = DRV_PARAM+4
rpm_gcr_bits      = DRV_PARAM+5
rpm_gcr_group     = DRV_PARAM+6
rpm_gcr_high      = DRV_PARAM+7
rpm_gcr_index     = DRV_PARAM+8
rpm_gcr_out       = DRV_PARAM+9
