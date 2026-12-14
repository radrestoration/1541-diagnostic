; Status byte returned by drive/format.s
FMT_OK         = 1
FMT_PROTECTED  = 2
FMT_NO_SYNC    = 3
FMT_NO_HEADER  = 4      ; sector 0 never seen (also: the track overlapped itself)
FMT_BAD_HEADER = 5
FMT_BAD_DATA   = 6
