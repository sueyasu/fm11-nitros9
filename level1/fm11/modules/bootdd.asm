* FM-11 Level 1: bind /DD once, before the first I$ChgDir.
* The descriptor's controller/geometry comes from the bootfile profile.
* Only its drive number changes; preserve all other descriptor fields.
FM11BindDD          leax      >FM11DDName,pcr
                    lda       #Devic+Objct
                    os9       F$Link
                    lbcs      FM11DDExit
                    lda       >$FD23
                    coma
                    anda      #3
                    ldx       M$Port+1,u
                    cmpx      #FM11_MDC_CMD
                    lbeq      FM11DDHD
                    cmpx      #FM11_MFDC_CMD
                    lbeq      FM11DD2D
                    cmpx      #FM11_FDC_CMD
                    lbne      FM11DDBad
                    cmpa      #2
                    lblo      FM11DDStdLow
                    adda      #8
                    lbra      FM11DDStore
FM11DDStdLow        adda      #2
                    lbra      FM11DDStore
FM11DD2D            cmpa      #2
                    lblo      FM11DDStore
                    adda      #6
                    lbra      FM11DDStore
FM11DDHD            tsta
                    lbne      FM11DDBad ; Level 1 supports only HDD0
                    lda       #4
FM11DDStore         cmpa      IT.DRV,u
                    lbeq      FM11DDUnlink
                    sta       IT.DRV,u
* The modified resident descriptor must still be a valid OS-9 module.
FM11DDCRC           pshs      u
                    ldd       M$Size,u
                    subd      #3
                    tfr       d,y
                    tfr       u,x
                    ldd       #$FFFF
                    pshs      d
                    pshs      a
                    tfr       s,u
                    os9       F$CRC
                    lbcs      FM11DDCRCError
                    ldx       3,s
                    ldd       M$Size,x
                    subd      #3
                    leax      d,x
                    lda       ,s
                    coma
                    sta       ,x
                    lda       1,s
                    coma
                    sta       1,x
                    lda       2,s
                    coma
                    sta       2,x
                    leas      3,s
                    puls      u
FM11DDUnlink        os9       F$UnLink
FM11DDExit          rts
FM11DDCRCError      leas      3,s
                    puls      u
                    pshs      cc,b
                    os9       F$UnLink
                    puls      cc,b,pc
FM11DDBad           os9       F$UnLink
                    ldb       #E$Unit
                    orcc      #Carry
                    rts
FM11DDName          fcs       /DD/
