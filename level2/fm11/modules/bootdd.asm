* FM-11 Level 2: bind /DD once, before the first I$ChgDir.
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
FM11DDHD            adda      #4
                    pshs      a
                    bsr       FM11DDStore
                    puls      a
                    lbcs      FM11DDExit
* HDD bootfiles contain a second descriptor of the same model, named
* H0 on disk. Bind its name AND unit to the selected physical HDD.
* Do not reserve the name H0 when booting from H1, H2 or H3.
                    pshs      a
                    leax      >FM11H0Name,pcr
                    lda       #Devic+Objct
                    os9       F$Link
                    puls      a
                    lbcs      FM11DDExit
                    sta       IT.DRV,u
                    suba      #4
                    adda      #$B0
                    pshs      a
                    ldd       M$Name,u
                    leax      d,u
                    puls      a
                    sta       1,x
                    lbra      FM11DDCRC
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
FM11H0Name          fcs       /H0/
