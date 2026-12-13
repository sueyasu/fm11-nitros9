* FM-11 Level 2: bind /DD once, before the first I$ChgDir.
* The descriptor's controller/geometry comes from the bootfile profile.
* Only its drive number changes; preserve all other descriptor fields.
FM11BindDD          leax      >FM11DDName,pcr
                    lda       #Devic+Objct
                    os9       F$Link
                    bcs       FM11DDExit
                    lda       >$FD23
                    coma
                    anda      #3
                    ldx       M$Port+1,u
                    cmpx      #FM11_MDC_CMD
                    beq       FM11DDHD
                    cmpx      #FM11_MFDC_CMD
                    beq       FM11DD2D
                    cmpx      #FM11_FDC_CMD
                    bne       FM11DDBad
                    cmpa      #2
                    blo       FM11DDStdLow
                    adda      #8
                    bra       FM11DDStore
FM11DDStdLow        adda      #2
                    bra       FM11DDStore
FM11DD2D            cmpa      #2
                    blo       FM11DDStore
                    adda      #6
                    bra       FM11DDStore
FM11DDHD            adda      #4
FM11DDStore         cmpa      IT.DRV,u
                    beq       FM11DDUnlink
                    sta       IT.DRV,u
* The modified resident descriptor must still be a valid OS-9 module.
                    pshs      u
                    ldd       M$Size,u
                    subd      #3
                    tfr       d,y
                    tfr       u,x
                    ldd       #$FFFF
                    pshs      d
                    pshs      a
                    tfr       s,u
                    os9       F$CRC
                    bcs       FM11DDCRCError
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
