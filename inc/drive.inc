; Drive-side memory convention (1541 RAM), shared by C64 code and payloads.
;
;   $0000-$0005  DOS job queue (bit 7 = pending, result code replaces it, 1 = OK)
;   $0300        payload code (job buffer 0); free while no DOS files are open
;   $0700-$076F  BAM buffer; the speed payload keeps its events here
;   $0770+       parameters in, results out; $077F = done flag
; Payloads run with interrupts off, so the drive cannot answer the bus until
; they finish. Callers wait the known run time, then read the results.
DRV_CODE   = $0300
DRV_PARAM  = $0770     ; payload input bytes
DRV_RESULT = $0780     ; payload output bytes (up to 128)
DRV_DONE   = $077F     ; set to $A5 by a payload when it has finished
