; Drive-side memory convention (1541 RAM), shared by C64 code and payloads.
; Payload code lives at $0300; parameters/results in the top buffer.
DRV_CODE   = $0300
DRV_PARAM  = $0770     ; payload input bytes
DRV_RESULT = $0780     ; payload output bytes (up to 128)
DRV_DONE   = $077F     ; set to $A5 by a payload when it has finished
