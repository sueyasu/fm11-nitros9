********************************************************************
* FM-11 editor input: decode ANSI/VT100 CSI/SS3 keys only at the UI.
* Never put this in the serial driver: ordinary paths must be byte exact.
* X -> one-byte buffer, Y=1 on success. B and X preserved on success;
* carry/B report I$Read/SS.Ready/F$Sleep errors. ESC alone/unknown
* sequence is a no-op ($00). Existing local-console bytes pass through.
********************************************************************
FMKeyF1             equ       $84
FMKeyF2             equ       $85
FMKeyF10            equ       $86

FMKeyRead           pshs      b,x
                    lbsr      FMKeyByte
                    lbcs      FMKeyFirstError
                    cmpy      #1
                    lbne      FMKeyReturn
                    lda       ,x
                    cmpa      #$1B
                    lbne      FMKeyReturn
* Five bytes of zero-padded key suffix plus length. Saved X at 7,S.
                    leas      -6,s
                    ldd       #0
                    std       ,s
                    std       2,s
                    std       4,s
                    lbsr      FMKeyNext
                    bcs       FMKeyPartial
                    lda       ,x
                    cmpa      #'[
                    beq       FMKeyPrefix
                    cmpa      #'O
                    bne       FMKeyDecoded        ESC followed by ordinary key
FMKeyPrefix         sta       ,s
                    inc       5,s
FMKeyLoop           lbsr      FMKeyNext
                    bcs       FMKeyPartial
                    lda       ,x
                    cmpa      #$20
                    blo       FMKeyDecoded        preserve next control key
                    cmpa      #$7F
                    bhs       FMKeyDecoded        preserve native extended key
                    ldb       5,s
                    cmpb      #5
                    bhs       FMKeyCount
                    sta       b,s
FMKeyCount          inc       5,s
* Linux console F1..F5: ESC [ [ A..E, not a final '['.
                    cmpa      #'[
                    bne       FMKeyFinal
                    cmpb      #1
                    bne       FMKeyFinal
                    ldb       ,s
                    cmpb      #'[
                    beq       FMKeyLoop
FMKeyFinal          cmpa      #$40
                    bhs       FMKeyLookup
                    ldb       5,s
                    cmpb      #32                 bound malformed sequences
                    blo       FMKeyLoop
                    bra       FMKeyIgnore
FMKeyLookup         ldb       5,s
                    cmpb      #5
                    bhi       FMKeyIgnore
                    leax      FMKeyTable,pcr
FMKeyCompare        tst       ,x
                    beq       FMKeyIgnore
                    ldd       ,x
                    cmpd      ,s
                    bne       FMKeySkip
                    ldd       2,x
                    cmpd      2,s
                    bne       FMKeySkip
                    lda       4,x
                    cmpa      4,s
                    bne       FMKeySkip
                    lda       5,x
                    bra       FMKeyDecoded
FMKeySkip           leax      6,x
                    bra       FMKeyCompare
FMKeyPartial        cmpb      #E$NotRdy
                    bne       FMKeyError
FMKeyIgnore         clra
FMKeyDecoded        ldx       7,s
                    sta       ,x
                    ldy       #1
                    leas      6,s
FMKeyReturn         andcc     #^Carry
                    puls      b,x,pc
FMKeyError          leas      6,s
FMKeyFirstError     leas      1,s                 keep error B
                    orcc      #Carry
                    puls      x,pc

* Only wait for a continuation after ESC. Ordinary input blocks in I$Read.
* At 300bps a character can take ~33ms. Four one-tick waits allow
* slower serial input without hanging forever on a lone Escape.
FMKeyNext           pshs      x
                    lda       #4
                    pshs      a
FMKeyPoll           clra
                    ldb       #SS.Ready
                    os9       I$GetStt
                    bcc       FMKeyAvailable
                    cmpb      #E$NotRdy
                    bne       FMKeyNextDone
                    tst       ,s
                    beq       FMKeyTimeout
                    dec       ,s
                    ldx       #2                  F$Sleep subtracts one tick
                    os9       F$Sleep
                    bcc       FMKeyPoll
                    bra       FMKeyNextDone
FMKeyTimeout        orcc      #Carry
FMKeyNextDone       leas      1,s
                    puls      x,pc
FMKeyAvailable      leas      1,s
                    puls      x
                    lbsr      FMKeyByte
                    bcs       FMKeyReadDone
                    cmpy      #1
                    beq       FMKeyReadDone
                    ldb       #E$EOF
                    orcc      #Carry
FMKeyReadDone       rts

* Read one byte through SCF. Its raw Read treats the first nonzero
* PD.EOF character as E$EOF (and consumes it rather than copying it).
* On a terminal whose EOF character is ESC, that is our ANSI prefix.
* Recover the discarded byte only after checking the actual path options.
* Do not change the shared path's EOF character or mistake RBF EOF for ESC.
FMKeyByte           clra
                    ldy       #1
                    os9       I$Read
                    bcc       FMKeyByteDone
                    cmpb      #E$EOF
                    bne       FMKeyByteError
                    pshs      x
                    leas      -32,s
                    leax      ,s
                    clra
                    ldb       #SS.Opt
                    os9       I$GetStt
                    bcs       FMKeyByteEOF
                    lda       ,s
                    cmpa      #DT.SCF
                    bne       FMKeyByteEOF
                    lda       (PD.EOF-PD.OPT),s
                    cmpa      #$1B
                    bne       FMKeyByteEOF
                    leas      32,s
                    puls      x
                    sta       ,x
                    ldy       #1
                    andcc     #^Carry
FMKeyByteDone       rts
FMKeyByteEOF        leas      32,s
                    puls      x
                    ldb       #E$EOF
FMKeyByteError      orcc      #Carry
                    rts

* Five-byte zero-padded suffix, then the editor's native key code.
* Home/End and Page keys produce the existing MinTED control codes.
FMKeyTable          fcb       '[,'A,0,0,0,$80
                    fcb       '[,'B,0,0,0,$81
                    fcb       '[,'D,0,0,0,$82
                    fcb       '[,'C,0,0,0,$83
                    fcb       'O,'A,0,0,0,$80
                    fcb       'O,'B,0,0,0,$81
                    fcb       'O,'D,0,0,0,$82
                    fcb       'O,'C,0,0,0,$83
                    fcb       '[,'H,0,0,0,$10
                    fcb       '[,'F,0,0,0,$11
                    fcb       'O,'H,0,0,0,$10
                    fcb       'O,'F,0,0,0,$11
                    fcb       '[,'1,'~,0,0,$10
                    fcb       '[,'7,'~,0,0,$10
                    fcb       '[,'4,'~,0,0,$11
                    fcb       '[,'8,'~,0,0,$11
                    fcb       '[,'3,'~,0,0,$7F
                    fcb       '[,'5,'~,0,0,$1C
                    fcb       '[,'6,'~,0,0,$1A
                    fcb       '[,'1,';,'2,'A,$1C
                    fcb       '[,'1,';,'2,'B,$1A
                    fcb       '[,'1,';,'2,'D,$18
                    fcb       '[,'1,';,'2,'C,$19
                    fcb       '[,'1,';,'5,'D,$10
                    fcb       '[,'1,';,'5,'C,$11
                    fcb       'O,'P,0,0,0,FMKeyF1
                    fcb       'O,'Q,0,0,0,FMKeyF2
                    fcb       '[,'1,'1,'~,0,FMKeyF1
                    fcb       '[,'1,'2,'~,0,FMKeyF2
                    fcb       '[,'2,'1,'~,0,FMKeyF10
                    fcb       '[,'[,'A,0,0,FMKeyF1
                    fcb       '[,'[,'B,0,0,FMKeyF2
                    fcb       0
