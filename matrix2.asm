; ============================================================
;  MATRIX RAIN 2.0 - with depth, for the Commodore 64 (PAL + NTSC)
;  64tass:  64tass --cbm-prg -a matrix2.asm -o matrix2.prg
;
;  Three layers in text mode, with one character set:
;   - far:  small, dark, slow letters   (columns with lay = 32)
;   - mid:  normal letters              (columns with lay = 0)
;   - near: fast letters of 2x2 characters, that pass in front
;  The clock and the logo stand in front of everything.
;
;  Far and mid are drawn in a hidden copy of the screen (back, bckcol)
;  and also on the real one, unless a near letter covers that cell
;  (cover). When a near letter goes away, the copy tells what was
;  behind it.
;
;  Keys: C colour   + - speed   D density   SPACE pause
;        T hidden text   K clock   H M hour/minute   S sound
;        2 second SID on/off   L Commodore logo: white, colours, rainbow, off
;        F1 help   F7 save settings   any other key = quit
; ============================================================

scr     = $0400
col     = $d800
glyphs  = $7400             ; 256 random glyph numbers
zpsave  = $7500             ; copy of zero page
speed   = $7600             ; frames per step, per column
kind1   = $7628             ; 0 = bright drop, 32 = background
kind2   = $7650
ncol    = $7678             ; colour just behind the head, per column
bcol    = $76a0             ; colour of the rest, per column
farglyph = $8d00            ; 256 small letters
newn    = $7700             ; new colours while recolouring
newb    = $7728
edbuf   = $7750             ; input field
clkcode = $7800             ; generated drawing code for the clock (1 KB)

lglyph  = $7000             ; glyphs of the logo cells
zpcopy  = $7100             ; our zero page while the KERNAL uses the disk
cfgbuf  = $7200             ; settings file
boxsav  = $7300             ; screen and colours under the message box

back    = $8000             ; far and mid layer: characters,
bckcol  = $8400             ;  colours,
cover   = $8800             ;  and 1 = hidden behind a near letter
lay     = $8c00             ; 0 = mid, 32 = far, per column
nchars  = $8c28             ; near: character per drop and row

tmark   = $02fc             ; "clock is running" + offset from TOD; survives
toffs   = $02fe             ;  RUN, but is cleared by a reset

COLS    = 40
ROWS    = 25
HMAX    = ROWS+4            ; head is done past this position
TMAX    = ROWS+6            ; tail is done: respawn the drop
DROPGAP = 7                 ; minimum distance (tail fades over 6 rows)
EMPTY   = $ff
        .include "codes.asm"
MSGMAX  = 16                ; maximum length of the hidden text
MSGTAIL = 36                ; long tail keeps the text readable for a while
WHITE   = 1                 ; colour of the head
RLINE   = 251               ; first raster line below the picture

; --- zero page: two drops per column --------------------------
cnt     = $02
h1      = cnt+COLS          ; positions are signed; <0 = above the screen
t1      = h1+COLS
h2      = t1+COLS
t2      = h2+COLS
rlo     = t2+COLS
rhi     = rlo+1
gi      = rhi+1
tmp     = gi+1
armed   = tmp+1             ; frames a key must still be held
dgap    = armed+1           ; density: gap mask,
dlen    = dgap+1            ; length mask,
dmin    = dlen+1            ; minimum length
paused  = dmin+1
msgcol  = paused+1          ; column with the hidden text, $ff = none
msgrow  = msgcol+1          ; row of its first letter
msgpend = msgrow+1          ; 1 = next new drop gets the text
timlo   = msgpend+1
timhi   = timlo+1
ptr     = timhi+1
ptr2    = ptr+2
lastmin = ptr2+2            ; last minute shown (BCD), $ff = redraw
synccnt = lastmin+1         ; minutes until the next Ultimate sync
clkn    = synccnt+1         ; number of clock cells
tlo     = clkn+1
thi     = tlo+1
dbits   = thi+1
row     = dbits+1
sndlo   = row+1             ; sound counter
sndhi   = sndlo+1
rbcol   = sndhi+1           ; rainbow: column that changes next
rbband  = rbcol+1           ; and the band it moves to (0-7)
oldn    = rbband+1
nn      = oldn+1
nb      = nn+1

; ============================================================
        * = $0801
        .word nextln, 2026
        .null $9e, format("%d", boot)
nextln  .word 0

boot    lda loaded              ; first RUN: get the settings from disk
        bne start
        inc loaded
        jsr loadcfg
start   sei
        cld
        ldx #2                  ; save zero page
-       lda 0,x
        sta zpsave,x
        inx
        bne -
        lda $0318               ; disable the RESTORE key
        sta nmisav
        lda $0319
        sta nmisav+1
        lda #<nmi
        sta $0318
        lda #>nmi
        sta $0319

        lda #$0b                ; screen off while setting up
        sta $d011
        ldx #0
        stx $d020
        stx $d021
        stx $d015
        stx $dc00               ; select all keyboard rows
        stx armed

        stx paused
        stx clkn
        stx sndlo
        stx sndhi
        lda #$60                ; rts: no clock yet
        sta clkcode
        inx
        stx synccnt
        dex
        stx msgpend
        dex
        stx msgcol
        stx timlo
        lda #2                  ; first text after a few seconds
        sta timhi
        lda #$ff
        sta lastmin
        jsr setdens
        jsr findsid
        jsr initsnd
        jsr makepal             ; last chosen colour
        jsr usepal
        jsr initover

        lda $dc04               ; seed: timer + raster + clock
        eor $d012
        sta rlo
        lda $dc05
        eor zpsave+$a2
        ora #1                  ; never 0
        sta rhi

; --- letters of the hidden text, at 100% and 50%; clear screen
        jsr msgfont
        ldx #MSGMAX*8-1
-       txa
        and #7
        tay
        lda charset+MSGC*8,x
        and mask2,y
        sta charset+(MSGC+MSGMAX)*8,x
        dex
        bpl -
        ldx #0
-       .for pg in range(4)
        lda #EMPTY
        sta scr+pg*256,x
        sta back+pg*256,x
        lda #0
        sta cover+pg*256,x
        .endfor
        inx
        bne -

; --- table of random glyphs ------------------------------------
-       jsr rng
        and #31
        cmp #NGLYPH
        bcs -
        sta glyphs,x
        inx
        bne -
        ldy #0                  ; and one of small letters
-       tya
        and #15
        cmp #NFAR
        bcc +
        sbc #7
+       adc #FARC               ; carry = 0 or 1: FARC..FARC+8 or so
        cmp #FARC+NFAR
        bcc +
        lda #FARC
+       sta farglyph,y
        iny
        bne -
        jsr nearinit

; --- columns ---------------------------------------------------
        ldx #COLS-1
-       jsr rng
        and #31
        eor #$ff                ; -1..-32
        sta h1,x
        jsr newspeed
        jsr newtail1
        lda #TMAX
        sta t2,x                ; forces placement behind drop 1
        jsr spawn2
        jsr rng
        and #7
        adc #1
        sta cnt,x
        dex
        bpl -

        lda #$1e                ; screen $0400, charset $3800
        sta $d018
        lda #$c8
        sta $d016
        lda $dd00
        ora #3
        sta $dd00
-       bit $d011               ; switch on outside the visible area only
        bpl -
        lda #$1b
        sta $d011

; ============================================================
;  main loop: once per frame, synced to the raster
;  (so it also runs right at Ultimate 64 turbo speeds)
; ============================================================
frame   lda #RLINE
-       cmp $d012
        beq -
-       cmp $d012
        bne -

        ldy $dc01               ; key pressed?
        iny
        beq nokey
        lda armed               ; 0 = already handled, wait for release
        beq docols              ; (also ignores the RETURN of RUN)
        dec armed
        bne docols              ; act on the 2nd frame only: debounce
        jmp dokey
nokey   lda #2
        sta armed
docols  lda sndon
        beq +
        jsr sound
+       lda paused
        beq +
        jsr drawover
        jmp frame
+       dec timlo               ; time for a hidden text?
        bne +
        dec timhi
        bne +
        inc msgpend
+

        ldx #COLS-1
colloop dec cnt,x
        beq step
nextcol dex
        bpl colloop
        jmp mutate

step    lda speed,x
        sta cnt,x

drop    .macro                  ; head, tail, kind, spawn
        inc \1,x
        lda \1,x
        cmp #HMAX               ; negative or past the end: nothing to do
        bcs nohead
        adc \3,x                ; carry = 0
        tay
        lda headlo,y
        sta jh+1
        lda headhi,y
        sta jh+2
jh      jsr $ffff
nohead  inc \2,x
        lda \2,x
        cmp #TMAX
        bcs notail
        adc \3,x
        tay
        lda taillo,y
        sta jt+1
        lda tailhi,y
        sta jt+2
jt      jsr $ffff
        jmp done
notail  bne done
        jsr \4
done
        .endmacro

        .block
        #drop h1, t1, kind1, spawn1
        .endblock
        cpx msgcol
        bne +
        jsr msgstep
+
        .block
        #drop h2, t2, kind2, spawn2
        .endblock
        lda overlay             ; heads passing behind the clock or the
        beq +                   ; logo are not white
        cpx boxx0
        bcc +
        cpx boxx1
        bcs +
        ldy h1,x
        jsr tint
        ldy h2,x
        jsr tint
+       jmp nextcol

tint    cpy boxy0
        bcc +
        cpy boxy1
        bcs +
        jsr backptr
        lda ncol,x
        sta tmp
        txa
        tay
        lda tmp
        jsr putcol
+       rts

backptr lda rowlo,y             ; ptr = row Y of back
        sta ptr
        lda rowhi,y
        clc
        adc #>(back-scr)
        sta ptr+1
        rts

; A = character or colour for column Y of the row in ptr: in the copy,
; and on the screen when nothing is in front of it
putcol  pha
        lda ptr+1
        clc
        adc #>(bckcol-back)
        sta ptr+1
        pla
        sta (ptr),y
        pha
        lda ptr+1
        adc #>(cover-bckcol)
        sta ptr+1
        lda (ptr),y
        bne +
        lda ptr+1
        adc #>(col-cover)
        sta ptr+1
        pla
        sta (ptr),y
        rts
+       pla
        rts
putchr  sta (ptr),y
        pha
        lda ptr+1
        clc
        adc #>(cover-back)
        sta ptr+1
        lda (ptr),y
        bne +
        lda ptr+1
        sec
        sbc #>(cover-scr)
        sta ptr+1
        pla
        sta (ptr),y
        rts
+       pla
        rts

; --- 16 random cells get another glyph -------------------------
mutate  jsr near
        .for i in range(4)
        jsr rng
        tay
        .for pg in range(4)
        ldx back+pg*256,y
        cpx #NGLYPH*3           ; normal letters only
        bcs +
        lda midlev,x            ; keep brightness
        ldx rhi
        adc glyphs+pg*7,x       ; carry = 0
        sta back+pg*256,y
        ldx cover+pg*256,y
        bne +
        sta scr+pg*256,y
+
        .endfor
        .endfor
        lda gi                  ; vary the order of the glyph table
        adc rlo
        sta gi
        lda palno
        cmp #NPAL
        bne +
        jsr rainbow
+       jsr drawover            ; last, on top of the rain
        jmp frame

; ============================================================
;  new drop, always behind the other one in the same column
; ============================================================
spawn   .macro                  ; head, tail, kind, tail of the other drop
        jsr rng
        lda \4,x
        sec
        sbc #DROPGAP
        bmi +
        lda #$ff
+       sta tmp
        lda rhi
        and dgap
        eor #$ff
        sec
        adc tmp                 ; min(-1, other-DROPGAP) - 0..dgap
        sta \1,x
        .endmacro

newtl   .macro
        jsr rng                 ; length dmin..dmin+dlen
        and dlen
        clc
        adc dmin
        eor #$ff
        sec
        adc \1,x
        sta \2,x
        lda lay,x
        sta \3,x
        .endmacro

spawn1  #spawn h1, t1, kind1, t2
        cpx msgcol              ; was this the hidden text?
        bne +
        lda #$ff
        sta msgcol
        sta timlo
        lda rlo                 ; next one in 2..5 x 256 frames
        and #3
        adc #1                  ; carry = 1
        sta timhi
+       lda msgpend
        beq +
        lda msglen
        beq +
        lda overlay             ; clock or logo: only the columns beside it
        beq msgclaim
        cpx boxx0
        bcc msgclaim
        cpx boxx1
        bcs msgclaim
+       jsr newspeed            ; column changes speed now and then
newtail1
        #newtl h1, t1, kind1
        rts

spawn2  #spawn h2, t2, kind2, t1
        #newtl h2, t2, kind2
        rts

newspeed                        ; the column goes to another layer
        jsr rng
        cmp #110                ; 3 out of 7 far away
        lda #0
        bcs +
        lda #32
+       sta lay,x
        lsr                     ; far = the slow half of the table
        lsr
        lsr
        sta tmp
        lda rlo
        and #3
        ora tmp
        ora tempo8
        tay
        lda speeds,y
        sta speed,x
        rts

; --- hidden text: a bright drop with a long tail ---------------
msgclaim
        stx msgcol
        lda #0
        sta msgpend
        sta kind1,x
        sta lay,x
        lda h1,x
        sec
        sbc #MSGTAIL
        sta t1,x
        lda #ROWS               ; random row where everything still fits
        sec
        sbc msglen
        sta tmp
        jsr rng
        and #15
-       cmp tmp
        bcc +
        sbc tmp
        bcs -
+       sta msgrow
msgspeed
        lda tempo8
        lsr
        lsr
        lsr
        tay
        lda msgspd,y
        sta speed,x
        rts

msgstep lda h1,x                ; head on a letter of the text?
        sec
        sbc msgrow
        cmp msglen
        bcs +
        adc #MSGC               ; carry = 0
        pha
        ldy h1,x
        jsr backptr
        txa
        tay
        pla
        jmp putchr
+       rts

rowlo   .byte <(scr+range(ROWS)*40)
rowhi   .byte >(scr+range(ROWS)*40)

; letters from the character ROM to glyph 47 and up
msgfont ldy #<msgtext
        ldx #>msgtext
        lda #>(charset+MSGC*8)
        sta ptr2+1
        lda #<(charset+MSGC*8)
fonttxt sty fontsrc+1           ; text X/Y to 16 glyphs, address ptr2+1/A
        stx fontsrc+2
        sta ptr2
        lda #$33                ; character ROM visible (IRQs are off)
        sta $01
        ldx #0
-       lda #$d0/8              ; ptr = $d000 + code*8
        sta ptr+1
fontsrc lda msgtext,x
        asl
        rol ptr+1
        asl
        rol ptr+1
        asl
        rol ptr+1
        sta ptr
        ldy #7
-       lda (ptr),y
        sta (ptr2),y
        dey
        bpl -
        lda ptr2
        clc
        adc #8
        sta ptr2
        bcc +
        inc ptr2+1
+       inx
        cpx #MSGMAX
        bne --
        lda #$37
        sta $01
        rts

; --- 16-bit xorshift, period 65535, preserves X and Y ----------
rng     lda rhi
        lsr
        lda rlo
        ror
        eor rhi
        sta rhi
        ror
        eor rlo
        sta rlo
        eor rhi
        sta rhi
        rts

; ============================================================
;  keys
; ============================================================
select  sta $dc00               ; select a matrix row and let the lines
        ldy #2                  ; settle; timed by the raster, so long
-       lda $d012               ; enough at turbo speed as well
-       cmp $d012
        beq -
        dey
        bne --
        lda $dc01
        rts

dokey   lda #$ff                ; no row selected but still a signal: joystick
        jsr select
        cmp #$ff
        bne kquit
        ldx #NKEYS-1
-       lda keyrow,x
        jsr select
        and keybit,x
        beq +
        dex
        bpl -
kquit   lda #0
        sta $dc00
        jmp exit
+       lda #0                  ; all rows again
        sta $dc00
        lda keyhi,x
        pha
        lda keylo,x
        pha
        rts

;             C       D       T       +       -       SPACE   K
;             H       M       S       F1
;             shift-L shift-R CTRL    C=
keyrow  .byte $7f,    $df,    $fe ; 2, L, F7
        .byte $fb,    $fb,    $fb,    $df,    $df,    $7f,    $ef
        .byte $f7,    $ef,    $fd,    $fe
        .byte $fd,    $bf,    $7f,    $7f
keybit  .byte $08,    $04,    $08
        .byte $10,    $04,    $40,    $01,    $08,    $10,    $20
        .byte $20,    $10,    $20,    $10
        .byte $80,    $10,    $04,    $20
keys    = (ksid2, klogo, ksave, kcolor, kdens, ktext, kfast, kslow, kpause, kclock, khour, kmin, ksound, khelp, kmod, kmod, kmod, kmod)
keylo   .byte <(keys-1)
keyhi   .byte >(keys-1)
NKEYS   = keylo-keybit

kmod    lda #1                  ; only shift etc.: keep watching
        sta armed
        jmp docols

kpause  lda paused
        eor #1
        sta paused
        jmp docols

kdens   ldx densno
        inx
        cpx #NDENS
        bcc +
        ldx #0
+       stx densno
        jsr setdens
        jmp docols

setdens ldx densno
        lda densgap,x
        sta dgap
        lda denslen,x
        sta dlen
        lda densmin,x
        sta dmin
        rts

kfast   lda tempo8
        cmp #8*(NTEMPO-1)
        beq kdone
        adc #8                  ; carry = 0
        bcc settempo
kslow   lda tempo8
        beq kdone
        sec
        sbc #8
settempo
        sta tempo8
        ldx #COLS-1             ; all columns at once
-       cpx msgcol
        beq +
        jsr newspeed
        jmp ++
+       jsr msgspeed
+       dex
        bpl -
kdone   jmp docols

; --- colour ----------------------------------------------------
kcolor  ldx palno
        inx
        cpx #NPAL+1             ; last one = rainbow
        bcc +
        ldx #0
+       stx palno
        jsr makepal
        lda #>col               ; recolour everything in one go
        jsr recol
        lda #>bckcol
        jsr recol
        jsr usepal
        jmp docols

recol   sta ptr+1
        lda #<col
        sta ptr
        ldx #ROWS
-       ldy #COLS-1
-       lda (ptr),y
        and #15                 ; upper nibble of colour RAM is noise
        cmp #WHITE
        beq ++
        cmp ncol,y
        beq +
        lda newb,y
        sta (ptr),y
        dey
        bpl -
        bmi rowdone
+       lda newn,y
        sta (ptr),y
+       dey
        bpl -
rowdone lda ptr
        clc
        adc #COLS
        sta ptr
        bcc +
        inc ptr+1
+       dex
        bne --
        rts

; --- moving rainbow: one column per frame -----------------------
; The bands shift right one column every 8 frames. Only the first
; column of each band changes, so there is just one column to
; recolour per frame.
rainbow ldx rbcol
        ldy rbband
        lda ncol,x
        sta oldn
        lda palnear+NPAL,y
        sta ncol,x
        sta nn
        lda palbody+NPAL,y
        sta bcol,x
        sta nb
        .for r in range(ROWS)
        lda bckcol+r*40,x
        and #15
        cmp #WHITE
        beq +++
        cmp oldn
        beq +
        lda nb
        .byte $2c               ; skips the next lda (bit abs)
+       lda nn
+       sta bckcol+r*40,x
        ldy cover+r*40,x
        bne +
        sta col+r*40,x
+
        .endfor
        ldy rbband
        iny                     ; next band
        tya
        and #7
        sta rbband
        txa
        clc
        adc #5
        cpy #7                  ; all 8 done: start one column further
        bne +
        adc #0                  ; carry = 1 from cpy
+       cmp #COLS
        bcc +
        sbc #COLS
+       sta rbcol
        rts

makepal lda #0                  ; rainbow starts at phase 0
        sta rbcol
        lda #7
        sta rbband
        ldy #COLS-1             ; palette palno -> newn/newb
-       ldx palno
        cpx #NPAL
        bcc +
        tya                     ; rainbow: 8 bands of 5 columns
        ldx #NPAL-1
        sec
-       inx
        sbc #5
        bcs -
+       lda palnear,x
        sta newn,y
        lda palbody,x
        sta newb,y
        dey
        bpl --
        rts

usepal  ldx #COLS-1
-       lda newn,x
        sta ncol,x
        lda newb,x
        sta bcol,x
        dex
        bpl -
        rts

;             green blue  amber red purple grey | rainbow
palnear .byte 13,   3,    7,    10,  10,   15,   10,7,15,13,13,3,10,15
palbody .byte 5,    14,   8,    2,   4,    12,   2,8,7,5,3,14,4,10
NPAL    = 6

;             normal heavy light
densgap .byte 15,     1,    31
denslen .byte 15,     15,   7
densmin .byte 6,      13,   6
NDENS   = 3

; frames per step; 8 choices per speed setting
speeds  .byte 5,6,7,9, 14,17,20,26
        .byte 3,4,5,6, 9,11,13,17
        .byte 2,3,3,4, 6,7,9,12
        .byte 2,2,2,3, 4,5,6,8
        .byte 1,1,2,2, 2,3,4,5
nspeeds .byte 8,5,3,2,2         ; near: plus 0 or 1
NTEMPO  = 5
midlev  .fill NGLYPH, 0
        .fill NGLYPH, NGLYPH
        .fill NGLYPH, 2*NGLYPH
msgspd  .byte 10,7,5,4,3

; ============================================================
;  clock.  The TOD clock of CIA 1 does the counting; it is always
;  started at 1:00:SS AM and the real time is TOD + toffs. That way
;  the 12-hour quirk of the CIA never matters.
;  If the Ultimate's Command Interface is enabled, the clock is
;  synced to it, and again every 10 minutes.
;  Every minute the clock jumps to another place, never closer than
;  CLKEDGE cells to the edge of the screen.
; ============================================================
CLKW    = 26
CLKH    = 7
CLKX0   = (COLS-CLKW)/2     ; first position: the middle
CLKY0   = (ROWS-CLKH)/2
CLKEDGE = 2
CLKNX   = COLS-CLKW-2*CLKEDGE+1 ; number of positions, at most 16
CLKNY   = ROWS-CLKH-2*CLKEDGE+1
UCI     = $df1c

clock   lda clkon
        beq clkrts
        lda $dc0b               ; latches the TOD registers
        lda $dc0a
        ldy $dc08               ; and releases them
        cmp lastmin
        bne newmin
        jsr rng                 ; now and then another glyph in the digits
        and #$7f
        cmp clkn
        bcs clkdraw
        jsr celptr
        ldx rhi
        lda glyphs,x
        ldy #1
        sta (ptr2),y
clkdraw lda #WHITE
        jmp clkcode
clkrts  rts

newmin  ldx lastmin             ; $ff = just switched on or set by hand:
        sta lastmin             ; stay in place
        txa
        pha
        jsr clkwipe
        pla
        tax
        inx
        beq +
        jsr clkmove
+       dec synccnt
        bne +
        lda #10
        sta synccnt
        jsr sync
+       jsr clkbuild
        jmp clkdraw

; choose another place, but not on top of a passing hidden text
clkmove ldx #40                 ; number of tries
-       dex
        beq ++
        jsr rng
        and #15
        cmp #CLKNX
        bcs -
        adc #CLKEDGE            ; carry = 0
        sta tmp
        cmp msgcol              ; left of the text column?
        beq -
        bcs +
        adc #CLKW
        cmp msgcol
        beq +
        bcs -
+       lda rlo
        and #15
        cmp #CLKNY
        bcs -
        adc #CLKEDGE
        cmp clky                ; always another row
        beq -
        sta clky
        sta boxy0
        clc
        adc #CLKH
        sta clky+1
        sta boxy1
        lda tmp
        sta clkx
        sta boxx0
        clc
        adc #CLKW
        sta clkx+1
        sta boxx1

tintbox ldx boxx0               ; heads that are already in the box
-       ldy h1,x
        jsr tint
        ldy h2,x
        jsr tint
        inx
        cpx boxx1
        bne -
+       rts

; ptr2 = clkcode + A*8, A < 128  (most cells: 08:08 = 126)
celptr  ora #<(clkcode/8)
        sta ptr2
        lda #>(clkcode/8)
        asl ptr2
        rol
        asl ptr2
        rol
        asl ptr2
        rol
        sta ptr2+1
        rts

; clock off or rebuild: remove the old digits
clkwipe ldx #0
        stx clkn
        lda #$60
        sta clkcode
; show the layers again where the clock or the logo was
restbox ldy boxy0
        sty row
-       ldx row
        lda rowlo,x
        sta ptr
        sta ptr2
        lda rowhi,x
        sta ptr+1
        ldy boxx0
-       lda ptr+1               ; covered?
        clc
        adc #>(cover-scr)
        sta ptr2+1
        lda (ptr2),y
        bne +
        lda ptr+1
        adc #>(back-scr)
        sta ptr2+1
        lda (ptr2),y
        sta (ptr),y
        lda ptr+1
        adc #>(bckcol-scr)
        sta ptr2+1
        lda (ptr2),y
        pha
        lda ptr+1
        adc #>(col-scr)
        sta ptr2+1
        pla
        sta (ptr2),y
+       iny
        cpy boxx1
        bne -
        inc row
        lda row
        cmp boxy1
        bne --
        jmp nearall

; work out the time and generate code per cell:
;   ldx #glyph / stx screen / sta colour
clkbuild
        lda $dc0b
        pha
        lda $dc0a
        ldy $dc08
        jsr bcd
        clc
        adc toffs
        sta tlo
        lda toffs+1
        adc #0
        sta thi
        pla
        pha
        and #$1f
        cmp #$12                ; 12 o'clock = 0
        bne +
        lda #0
+       jsr bcd
        tay
        pla
        bpl +
        tya
        clc
        adc #12
        tay
+       jsr addhours
        ldy #0                  ; tlo/thi = minutes -> hours in Y
-       lda tlo
        sec
        sbc #60
        tax
        lda thi
        sbc #0
        bcc +
        sta thi
        stx tlo
        iny
        bne -
+       lda tlo
        pha
        tya
        ldy clkx
        jsr two
        lda clkx                ; colon
        clc
        adc #12
        tay
        ldx #10
        jsr digit
        lda clkx
        clc
        adc #15
        tay
        pla
        jsr two
        lda clkn
        jsr celptr
        ldy #0
        lda #$60
        sta (ptr2),y
        rts

two     ldx #$ff                ; A = 0..59 as two digits at column Y
        sec
-       inx
        sbc #10
        bcs -
        adc #10
        pha
        jsr digit
        tya
        clc
        adc #6
        tay
        pla
        tax
digit   sty tmp                 ; digit X at column tmp, preserves Y
        txa
        asl
        asl
        asl
        sec
        sbc times1,x            ; X*7
        tax
        lda clky
        sta row
-       lda digits,x
        sta dbits
        ldy tmp
-       asl dbits
        bcc +
        jsr cell
+       iny
        lda dbits
        bne -
        inx
        inc row
        lda row
        cmp clky+1
        bne --
        ldy tmp
        rts
times1  .byte 0,1,2,3,4,5,6,7,8,9,10

cell    txa
        pha
        tya                     ; code for the cell at column Y, row `row`
        pha
        ldx row
        clc
        adc rowlo,x
        sta ptr
        lda rowhi,x
        adc #0
        sta ptr+1
        lda clkn
        jsr celptr
        inc clkn
        jsr rng
        tax
        ldy #0
        lda #$a2                ; ldx #glyph
        sta (ptr2),y
        iny
        lda glyphs,x
        sta (ptr2),y
        iny
        lda #$8e                ; stx screen
        sta (ptr2),y
        iny
        lda ptr
        sta (ptr2),y
        iny
        lda ptr+1
        sta (ptr2),y
        iny
        lda #$8d                ; sta colour
        sta (ptr2),y
        iny
        lda ptr
        sta (ptr2),y
        iny
        lda ptr+1
        clc
        adc #>(col-scr)
        sta (ptr2),y
        pla
        tay
        pla
        tax
        rts

bcd     pha                     ; BCD -> binary
        lsr
        lsr
        lsr
        lsr
        sta tmp
        asl
        asl
        adc tmp
        asl
        sta tmp
        pla
        and #15
        clc
        adc tmp
        rts

addhours                        ; tlo/thi += Y*60, modulo 24 hours
        cpy #0
        beq mod24
-       jsr add60
        dey
        bne -
mod24   lda thi
        cmp #>1440
        bcc +
        bne sub24
        lda tlo
        cmp #<1440
        bcc +
sub24   lda tlo
        sec
        sbc #<1440
        sta tlo
        lda thi
        sbc #>1440
        sta thi
        jmp mod24
+       rts
add60   lda #60
addmin  clc
        adc tlo
        sta tlo
        bcc +
        inc thi
+       rts

; start TOD at 1:00:A
settod  pha
        lda $dc0e               ; 50 or 60 Hz
        and #$7f
        ldx $02a6               ; KERNAL: 1 = PAL
        beq +
        ora #$80
+       sta $dc0e
        lda $dc0f
        and #$7f
        sta $dc0f
        lda #1
        sta $dc0b
        ldx #0
        stx $dc0a
        stx lastmin
        pla
        sta $dc09
        stx $dc08               ; running
        lda #$4d
        sta tmark
        lda #$58
        sta tmark+1
        rts

; sync to the Ultimate; without one, 12:00 the first time
sync    jsr ucitime
        bcc uciset
        lda tmark
        cmp #$4d
        bne +
        lda tmark+1
        cmp #$58
        beq syncrts             ; already running
+       lda #<(11*60)           ; 1:00 + 11 hours
        sta toffs
        lda #>(11*60)
        sta toffs+1
        lda #0
        jmp settod

uciset  lda #0                  ; "YYYY/MM/DD HH:MM:SS" in edbuf
        sta thi
        lda edbuf+14
        ldx edbuf+15
        jsr asc
        jsr bcd
        sta tlo
        lda edbuf+11
        ldx edbuf+12
        jsr asc
        jsr bcd
        clc
        adc #23                 ; TOD starts at 1:00, so minus 1 hour
        tay
        jsr addhours
        lda tlo
        sta toffs
        lda thi
        sta toffs+1
        lda edbuf+17
        ldx edbuf+18
        jsr asc
        jmp settod
syncrts rts

asc     asl                     ; two ASCII digits -> BCD
        asl
        asl
        asl
        sta tmp
        txa
        and #15
        ora tmp
        rts

; Ultimate Command Interface: DOS command GET_TIME.
; carry = 0 if edbuf holds a valid time
ucitime lda UCI+1
        cmp #$c9
        bne ucino
        ldy #$00                ; wait until idle
        jsr uciwait
        bcs uciabrt
        lda #$01                ; DOS
        sta UCI+1
        lda #$26                ; GET_TIME
        sta UCI+1
        lda #$01                ; execute
        sta UCI
        ldy #$20                ; reply ready?
        jsr uciwait
        bcs uciabrt
        ldx #0
-       bit UCI
        bpl +
        lda UCI+2
        cpx #19
        bcs -
        sta edbuf,x
        inx
        bne -
+       ldy #0
-       bit UCI                 ; discard the status text
        bvc +
        lda UCI+3
        iny
        bne -
+       lda #$02                ; received
        sta UCI
        cpx #19
        bne ucino
        lda edbuf+13
        cmp #':'
        bne ucino
        cmp edbuf+16
        bne ucino
        clc
        rts
uciabrt lda #$04
        sta UCI
ucino   sec
        rts

uciwait sty tmp                 ; until state = Y, with a timeout
        ldx #0
        ldy #0
-       lda UCI
        and #$30
        cmp tmp
        clc
        beq +
        dex
        bne -
        dey
        bne -
        sec
+       rts

kclock  lda logomode            ; the clock replaces the logo
        beq +
        jsr logowipe
        lda #0
        sta logomode
+       lda clkon
        eor #1
        sta clkon
        bne +
        jsr clkwipe
+       jsr initover
        jmp docols

klogo   lda clkon               ; the logo replaces the clock
        beq +
        jsr clkwipe
        lda #0
        sta clkon
+       ldx logomode
        inx
        cpx #4
        bcc +
        jsr logowipe
        ldx #0
+       stx logomode
        jsr initover
        jmp docols

; box and contents of whatever is on: clock, logo or nothing
initover
        lda clkon
        beq +
        ldx #3
        lda #$ff                ; draw and sync right away
        sta lastmin
        lda #1
        sta synccnt
        bne ++
+       ldx #7
        lda logomode
        beq +
+       sta overlay
        ldy #3
-       lda boxes,x
        sta boxx0,y
        dex
        dey
        bpl -
        jsr tintbox
        lda logomode
        beq +
        ldx #0                  ; fill the logo with glyphs
-       lda glyphs,x
        sta lglyph,x
        inx
        bne -
        jsr logocols
+       rts

overlay .byte 0                 ; 0 = nothing on top of the rain
boxx0   .byte 0                 ; columns and rows, end is exclusive
boxx1   .byte 0
boxy0   .byte 0
boxy1   .byte 0
boxes
clkx    .byte CLKX0, CLKX0+CLKW   ; changes every minute
clky    .byte CLKY0, CLKY0+CLKH
        .byte LOGOX, LOGOX+LOGOW, LOGOY, LOGOY+LOGOH

drawover
        lda clkon
        beq +
        jmp clock
+       lda logomode
        bne logo
        rts

; ============================================================
;  Commodore logo, made of characters: C = blue, U = upper flag,
;  L = lower flag. The assembler turns it into code per cell; the
;  colour comes from a table per row.
; ============================================================
LOGOX   = 11
LOGOY   = 5
LOGOW   = 18
LOGOH   = 15
; C = the C, F = the flags
art0    = ".....CCCCCC......."
art1    = "...CCCCCCCC......."
art2    = "..CCCCCCCCC......."
art3    = ".CCCCCCCCCC......."
art4    = ".CCCC.......FFFFFF"
art5    = "CCCC........FFFFF."
art6    = "CCCC........FFFF.."
art7    = "CCCC.............."
art8    = "CCCC........FFFF.."
art9    = "CCCC........FFFFF."
art10   = ".CCCC.......FFFFFF"
art11   = ".CCCCCCCCCC......."
art12   = "..CCCCCCCCC......."
art13   = "...CCCCCCCC......."
art14   = ".....CCCCCC......."
logoart = (art0,art1,art2,art3,art4,art5,art6,art7,art8,art9,art10,art11,art12,art13,art14)

logo    ldx rhi                 ; now and then another glyph
        cpx #LOGON
        bcs +
        ldy rlo
        lda glyphs,y
        sta lglyph,x
+       lda logomode
        cmp #3
        bne +
        lda paused
        bne +
        dec lphase              ; moving rainbow: one row per 8 frames
        lda lphase
        and #7
        bne +
        jsr logocols
+
logocode
cell_n  := 0
        .for r in range(LOGOH)
        .for part in "CF"
        .if part in logoart[r]
        lda (part == "C") ? lcolc+r : lcolf+r
        .for c in range(LOGOW)
        .if logoart[r][c] == part
        ldx lglyph+cell_n
        stx scr+(LOGOY+r)*40+LOGOX+c
        sta col+(LOGOY+r)*40+LOGOX+c
cell_n  := cell_n+1
        .endif
        .endfor
        .endif
        .endfor
        .endfor
        rts
LOGON   = cell_n

logowipe = restbox

logocols                        ; colours per row for this mode
        ldx #LOGOH-1
-       lda logomode
        cmp #2
        beq commod
        lda #WHITE
        bcc both
        lda lphase              ; rainbow: bands of 2 rows
        lsr
        lsr
        lsr
        sta tmp
        txa
        clc
        adc tmp
        lsr
        and #7
        tay
        lda palbody+NPAL,y
both    sta lcolc,x
        sta lcolf,x
        bne nxt
commod  lda #14                 ; light blue, red lower flag
        sta lcolc,x
        cpx #LOGOH/2
        bcc +
        lda #2
+       sta lcolf,x
nxt     dex
        bpl -
        rts

lphase  .byte 0
lcolc   .fill LOGOH, 0
lcolf   .fill LOGOH, 0

khour   ldy #60
        bne +
kmin    ldy #1
+       lda clkon
        bne +
        jmp docols
+       sty tmp
        lda toffs
        sta tlo
        lda toffs+1
        sta thi
        lda tmp
        jsr addmin
        jsr mod24
        lda tlo
        sta toffs
        lda thi
        sta toffs+1
        lda #$ff
        sta lastmin
        inc synccnt             ; this is not an elapsed minute
        lda #8                  ; hold = repeat
        sta armed
        jmp docols

digits  ; 5 wide, 7 high, digits 0-9 and colon
        .byte %11111000,%11011000,%11011000,%11011000,%11011000,%11011000,%11111000
        .byte %00110000,%01110000,%00110000,%00110000,%00110000,%00110000,%01111000
        .byte %11111000,%00011000,%00011000,%11111000,%11000000,%11000000,%11111000
        .byte %11111000,%00011000,%00011000,%01111000,%00011000,%00011000,%11111000
        .byte %11011000,%11011000,%11011000,%11111000,%00011000,%00011000,%00011000
        .byte %11111000,%11000000,%11000000,%11111000,%00011000,%00011000,%11111000
        .byte %11111000,%11000000,%11000000,%11111000,%11011000,%11011000,%11111000
        .byte %11111000,%00011000,%00011000,%00110000,%00110000,%00110000,%00110000
        .byte %11111000,%11011000,%11011000,%11111000,%11011000,%11011000,%11111000
        .byte %11111000,%11011000,%11011000,%11111000,%00011000,%00011000,%11111000
        .byte 0,%11000000,0,0,0,%11000000,0

; ============================================================
;  sound: a low hum around 55 Hz. Two detuned sawtooths and a soft
;  octave through a low-pass filter. The volume swells and sinks in
;  20 seconds; that is left to the slow envelopes of the SID, which
;  have finer steps than the volume register. The pitch drifts up
;  and down by about half a semitone in 40 seconds.
;  A second SID at $d420 is used when there is one: a quarter cycle
;  apart and slightly detuned, for a wide stereo hum.
; ============================================================
ksound  lda sndon
        eor #1
        sta sndon
        jsr initsnd
        jmp docols

initsnd jsr silence
        lda sndon
        beq +
        lda #0
        sta sndlo
        sta sndhi
        ldx #SIDN-1
-       lda sidinit,x
        sta $d400,x
        bit sid2
        bpl skip
        sta $d420,x
skip
        dex
        bpl -
+       rts

silence ldx #$18
        lda #0
-       sta $d400,x
        bit sid2
        bpl skip2
        sta $d420,x
skip2
        dex
        bpl -
        rts

hum     .macro                  ; SID, phase (x 256 frames), detune
        lda sndhi               ; pitch: triangle over 2048 frames
        clc
        adc #\2
        sta dbits
        and #3
        sta row
        lda sndlo
        lsr row
        ror
        lsr row
        ror
        lsr
        lsr                     ; 0-63
        ldy dbits
        cpy #0
        sta tmp
        tya
        and #4
        beq up
        lda tmp
        eor #63
        sta tmp
up      lda tmp
        clc
        adc #<($03a9-32+\3)
        sta \1
        lda #>($03a9-32+\3)     ; no carry: checked below
        sta \1+1
        .cerror (($03a9-32+\3) & $ff) > 255-63-5, "pitch overflow"
        lda tmp
        adc #<($03a9-32+\3+5)
        sta \1+7
        lda #>($03a9-32+\3+5)
        sta \1+8
        lda tmp                 ; one octave up
        clc
        adc #<($03a9-32+\3)
        asl
        sta \1+14
        lda #>($03a9-32+\3)
        rol
        sta \1+15

        lda dbits               ; volume: 512 frames up, 512 down
        lsr
        and #1
        eor #1                  ; gate
        ora #$20
        sta \1+4
        sta \1+11
        and #1
        ora #$10
        sta \1+18
        lda dbits               ; the filter opens and closes with it
        lsr
        lda sndlo
        ror                     ; 0-255 over 512 frames
        lsr
        lsr
        lsr
        lsr                     ; 0-15
        sta tmp
        lda dbits
        and #2
        beq open
        lda tmp
        eor #15
        sta tmp
open    lda tmp
        clc
        adc #8
        sta \1+22
        .endmacro

sound   inc sndlo
        bne +
        inc sndhi
+       .block
        #hum $d400, 0, 0
        .endblock
        bit sid2
        bmi +
        rts
+
        .block
        #hum $d420, 1, 3
        .endblock
        rts

;             freq    pulse wave AD  SR
sidinit .byte $a9,$03,0,8,  $20, $f0,$ff
        .byte $ae,$03,0,8,  $20, $f0,$ff
        .byte $52,$07,0,8,  $10, $f0,$8f
        .byte 0,$08,$33,$1f     ; filter on voices 1+2, low-pass, volume 15
SIDN    = * - sidinit

sid2    .byte 0                 ; $80 = second SID in use
found2  .byte 0                 ; $80 = there is one at $d420

; key 2: second SID on/off, while the first one plays on
ksid2   lda found2
        beq kend
        lda sid2on
        eor #1
        sta sid2on
        bne +
        sta sid2
        ldx #$18                ; off: A = 0
-       sta $d420,x
        dex
        bpl -
        bmi kend
+       lda #$80
        sta sid2
        lda sndon
        beq kend
        ldx #SIDN-1
-       lda sidinit,x
        sta $d420,x
        dex
        bpl -
kend    jmp docols

; without a second SID, $d420 can be a mirror of the first one.
; Run oscillator 3 of the second, reset it on the first, and see
; if it still moves
findsid lda #0
        sta found2
        lda #$80                ; silence both
        sta sid2
        jsr silence
        lda #$ff
        sta $d42e
        sta $d42f
        lda #$20
        sta $d432
        lda #$08
        sta $d412
        ldx #16
        lda $d43b
        sta tmp
-       ldy $d012
-       cpy $d012
        beq -
        lda $d43b
        cmp tmp
        bne +
        dex
        bne --
        beq ++
+       lda #$80
        sta found2
+       jsr silence
        lda sid2on
        beq +
        lda found2
+       sta sid2
        rts

; --- settings: kept when you RUN again, and written to disk by F7
palno   .byte 0
clkon   .byte 0
logomode .byte 0                ; 0 off, 1 white, 2 Commodore, 3 rainbow
sndon   .byte 0
sid2on  .byte 1                 ; use the second SID if there is one
densno  .byte 0
tempo8  .byte 2*8               ; tempo * 8
msglen  .byte len(DEFMSG)
        .enc "screen"
DEFMSG  = "wake up neo"
msgtext .text DEFMSG
        .fill MSGMAX-len(DEFMSG), $20

; ============================================================
;  hidden text input, using the KERNAL keyboard routines
; ============================================================
edline  = scr+11*40+12

blank   jsr leave               ; black screen, light green letters
        lda #0
        sta $d020
        sta $d021
        ldx #0
-       lda #13
        .for pg in range(4)
        sta col+pg*256,x
        .endfor
        lda #$20
        .for pg in range(4)
        sta scr+pg*256,x
        .endfor
        inx
        bne -
        inc $cc                 ; KERNAL cursor off
        rts

HLPW    = 26
khelp   jsr blank
        lda #<hlptxt
        sta $fb
        lda #>hlptxt
        sta $fc
        ldx #0
-       lda hrowlo,x
        sta $fd
        lda hrowhi,x
        sta $fe
        ldy #HLPW-1
-       lda ($fb),y
        sta ($fd),y
        dey
        bpl -
        lda $fb
        clc
        adc #HLPW
        sta $fb
        bcc +
        inc $fc
+       inx
        cpx #HLPN
        bne --
        cli
-       jsr $ffe4
        beq -
        jmp start

HLPN    = 13
hrowlo  .byte <(scr+(range(HLPN)*2)*40+7)
hrowhi  .byte >(scr+(range(HLPN)*2)*40+7)
hlptxt  .text "matrix rain 2.0 - keys    "
        .text "c       colour            "
        .text "+ - d   speed / density   "
        .text "space   pause             "
        .text "t       hidden text       "
        .text "k       clock on/off      "
        .text "h m     hour/minute ahead "
        .text "l       commodore logo    "
        .text "s 2     sound / second sid"
        .text "f1      this help         "
        .text "f7      save settings     "
        .text "any other key = quit      "
        .text "press a key               "

ktext   jsr blank
        ldx #MSGMAX-1
-       lda msgtext,x
        sta edbuf,x
        dex
        bpl -
        ldx #txt2-txt1-1
-       lda txt1,x
        sta scr+8*40+8,x
        dex
        bpl -
        ldx #txt3-txt2-1
-       lda txt2,x
        sta scr+14*40+7,x
        dex
        bpl -
        ldx #txt4-txt3-1
-       lda txt3,x
        sta scr+16*40+7,x
        dex
        bpl -
        lda msglen
        sta edlen
        cli

eddraw  ldx #0                  ; text, cursor, dots
-       lda edbuf,x
        cpx edlen
        bcc +
        lda #$a0
        cpx edlen
        beq +
        lda #$2e
+       cpx #MSGMAX             ; full: cursor behind the field
        bne +
        lda #$20
        cpx edlen
        bne +
        lda #$a0
+       sta edline,x
        inx
        cpx #MSGMAX+1
        bne -

edkey   jsr $ffe4
        beq edkey
        ldx edlen
        cmp #$0d
        beq edok
        cmp #$03                ; RUN/STOP: change nothing
        beq edend
        cmp #$14
        beq eddel
        cmp #$93                ; SHIFT+CLR: clear all
        beq edclr
        cmp #$c1                ; shifted capital -> letter
        bcc +
        cmp #$db
        bcs edkey
        and #$7f
+       cmp #$20
        bcc edkey
        cmp #$60
        bcs edkey
        cmp #$40
        bcc +
        and #$1f                ; PETSCII -> screen code
+       cpx #MSGMAX
        bcs edkey
        sta edbuf,x
        inc edlen
        bne eddraw
edclr   ldx #1
eddel   dex
        bmi edkey
        stx edlen
        jmp eddraw

edok    stx msglen
        ldx #MSGMAX-1
-       lda edbuf,x
        sta msgtext,x
        dex
        bpl -
edend   jmp start               ; rebuild everything

edlen   .byte 0
loaded  .byte 0
txt1      .text "  hidden text (max 16)  "
txt2      .text "return = ok     empty = off"
txt3      .text "del = erase     stop = back"
txt4
        .enc "none"

; ============================================================
;  F7: save the settings to disk, as a small file next to the
;  program. The rain stands still with a message on top of it.
; ============================================================
BOXW    = MSGMAX+2
BOXPOS  = 11*40+11
ksave   ldx #BOXW-1             ; keep what is under the box
-       .for r in range(3)
        lda scr+BOXPOS+r*40,x
        sta boxsav+r*BOXW,x
        lda col+BOXPOS+r*40,x
        sta boxsav+(3+r)*BOXW,x
        lda #EMPTY
        sta scr+BOXPOS+r*40,x
        .endfor
        dex
        bpl -
        ldx #MSGMAX-1
-       txa
        clc
        adc #BOXC
        sta scr+BOXPOS+41,x
        lda #WHITE
        sta col+BOXPOS+41,x
        dex
        bpl -
        ldy #<txsave
        ldx #>txsave
        jsr boxtext

        ldx #2                  ; give the KERNAL its zero page back
-       lda 0,x
        sta zpcopy,x
        lda zpsave,x
        sta 0,x
        inx
        bne -
        jsr savecfg
        php                     ; carry = failed
        sei
        ldx #0
        stx $dc00               ; select all keyboard rows again
        pla
        tay
        ldx #2
-       lda zpcopy,x
        sta 0,x
        inx
        bne -
        ldx #50                 ; show the message for a second
        tya
        lsr
        bcc +
        ldy #<txfail
        ldx #>txfail
        jsr boxtext
        ldx #150                ; an error for three seconds
+
-       lda #RLINE
-       cmp $d012
        bne -
-       cmp $d012
        beq -
        dex
        bne ---

        ldx #BOXW-1             ; everything back as it was
-       .for r in range(3)
        lda boxsav+r*BOXW,x
        sta scr+BOXPOS+r*40,x
        lda boxsav+(3+r)*BOXW,x
        sta col+BOXPOS+r*40,x
        .endfor
        dex
        bpl -
        jmp docols

boxtext lda #>(charset+BOXC*8)
        sta ptr2+1
        lda #<(charset+BOXC*8)
        jmp fonttxt

        .enc "screen"
txsave  .text "     saving     "
txfail  .text "  save failed   "
        .enc "none"

; --- file: 2 bytes id, the settings, checksum --------------------
CFGN    = msgtext+MSGMAX-palno
CFGID   = $314d

savecfg ldx #CFGN-1
-       lda palno,x
        sta cfgbuf+2,x
        dex
        bpl -
        lda #<CFGID
        sta cfgbuf
        lda #>CFGID
        sta cfgbuf+1
        jsr cfgsum
        sta cfgbuf+2+CFGN
        jsr setdev
        bcs savend
        lda #cfgend-cfgdel      ; replace the old file
        ldx #<cfgdel
        ldy #>cfgdel
        jsr command
        jsr cfgfile
        lda #<cfgbuf
        sta $fb
        lda #>cfgbuf
        sta $fc
        lda #$fb
        ldx #<(cfgbuf+3+CFGN)
        ldy #>(cfgbuf+3+CFGN)
        jsr $ffd8
        bcs +
        lda #0
        jsr command             ; what does the drive say?
        cmp #"0"
        beq cfgok
        sec
+
savend  rts
cfgok   clc
        rts

loadcfg jsr setdev
        bcs nodrv
        jsr cfgfile
        lda #0
        ldx #<cfgbuf
        ldy #>cfgbuf
        jsr $ffd5
        lda #0
        bcs command             ; no file: read the error, so that the
        jsr cfgsum              ; drive stops blinking
        cmp cfgbuf+2+CFGN
        bne +
        lda cfgbuf
        cmp #<CFGID
        bne +
        lda cfgbuf+1
        cmp #>CFGID
        bne +
        ldx #CFGN-1
-       lda cfgbuf+2,x
        sta palno,x
        dex
        bpl -
+       rts

cfgsum  lda #$a5
        ldx #CFGN-1
-       clc
        adc cfgbuf+2,x
        dex
        bpl -
        rts

setdev  lda $ba                 ; the drive we were loaded from
        cmp #8
        bcs +
        lda #8
        sta $ba
+       lda #0                  ; no KERNAL messages
        sta $90
        jsr $ff90
        lda $ba                 ; is there a drive at all? The KERNAL
        jsr $ffb1               ; would wait forever for its status
        jsr $ffae
        lda $90
        asl                     ; carry = no drive
nodrv   rts

cfgfile lda #cfgend-cfgname
        ldx #<cfgname
        ldy #>cfgname
        jsr $ffbd
        lda #1
        ldx $ba
        ldy #0
        jmp $ffba

; send a command (length A), return the first character of the status
command jsr $ffbd
        lda #15
        ldx $ba
        tay
        jsr $ffba
        jsr $ffc0
        lda #"?"
        bcs cmdend
        ldx #15
        jsr $ffc6
        lda #"?"
        bcs cmdend
        jsr $ffcf
        pha
-       jsr $ffb7
        bne +
        jsr $ffcf
        cmp #13
        bne -
+       pla
cmdend  pha
        jsr $ffcc
        lda #15
        jsr $ffc3
        pla
        rts

cfgdel  .text "s0:"
cfgname .text "matrix2.cfg"
cfgend

; ============================================================
;  back to BASIC
; ============================================================
exit    jsr leave
        cli
        rts

leave   jsr silence
lvwait  ldx #COLS-1             ; wait until the key is released
-       lda #$ff
        cmp $dc01
        bne lvwait
        dex
        bpl -
        ldx #2
-       lda zpsave,x
        sta 0,x
        inx
        bne -
        lda nmisav
        sta $0318
        lda nmisav+1
        sta $0319
        lda #$7f
        sta $dc00
        jsr $ff81               ; restore VIC and screen editor
        lda #0
        sta $c6                 ; empty keyboard buffer
        rts

nmi     rti
nmisav  .word 0

        .cerror * > $3800, "program too big"

; ============================================================
;  character set, used where it is loaded
; ============================================================
        * = $3800
        .include "charset.asm"

; ============================================================
;  near layer: one drop of large letters in each zone of 8 columns
; ============================================================
NDROPS      = 5
NROWS   = 13                    ; rows of 2; only half of the last one shows

nearinit
        ldx #NDROPS-1
-       lda #$ff
        sta ntl,x
        jsr nspawn
        dex
        bpl -
        rts

near    ldx #NDROPS-1
nloop   dec ncn,x
        beq +
        dex
        bpl nloop
        rts
+       jsr nstep
        dex
        bpl nloop
        rts

nstep   lda nsp,x
        sta ncn,x
        inc nhd,x
        lda nhd,x
        cmp #NROWS
        bcs +
        sta nrow
-       jsr rng                 ; new letter
        and #15
        cmp #NNEAR
        bcs -
        asl
        asl
        adc #NEARC              ; carry = 0
        jsr nslot
        sta nchars,y
        jsr nput
+       ldy nhd,x               ; one behind the head: light tint
        dey
        jsr nredraw
        lda nhd,x               ; four behind: dark tint
        sec
        sbc #4
        tay
        jsr nredraw
        inc ntl,x
        lda ntl,x
        cmp #NROWS
        bcs +
        sta nrow
        jsr nslot               ; tail: 50%
        lda nchars,y
        clc
        adc #NNEAR*4
        sta nchars,y
        jsr nput
+       lda ntl,x
        sec
        sbc #2
        cmp #NROWS
        bcs +
        sta nrow
        jmp nerase
+       cmp #NROWS+2
        beq nspawn
        rts

; new drop: another place in its zone, but not over a hidden text
nspawn  jsr rng
        and #7
        cmp #7
        beq nspawn
        ora nzone,x
        sta nx,x
        cmp msgcol
        beq nspawn
        clc
        adc #1
        cmp msgcol
        beq nspawn
        jsr rng
        and #3
        clc
        adc dgap
        lsr
        lsr
        eor #$ff                ; wait outside the screen
        sta nhd,x
        jsr rng
        and #3
        adc #4
        eor #$ff
        sec
        adc nhd,x
        sta ntl,x
        lda tempo8
        lsr
        lsr
        lsr
        tay
        lda rlo
        and #1
        clc
        adc nspeeds,y
        sta nsp,x
        sta ncn,x
        rts

nslot   pha                     ; Y = index of drop X, row nrow
        lda ntimes,x
        clc
        adc nrow
        tay
        pla
        rts

nredraw cpy #NROWS              ; draw row Y again, if it exists
        bcs +
        sty nrow
        jsr nslot
        jmp nput
+       rts

; all near letters again, after the clock or the logo has moved
nearall ldx #NDROPS-1
-       lda #NROWS-1
        sta nall
-       lda nall
        sec                     ; between the tail (1 back) and the head?
        sbc ntl,x
        clc
        adc #1
        bmi +
        lda nhd,x
        sec
        sbc nall
        bmi +
        ldy nall
        jsr nredraw
+       dec nall
        bpl -
        dex
        bpl --
        rts

; draw letter nchars,y of drop X at row nrow. The colour follows from
; the distance to the head.
nput    lda nchars,y
        sta nchr
        ldy nx,x
        lda nhd,x
        sec
        sbc nrow
        bne ++
        lda overlay             ; heads behind the clock are not white
        beq +
        iny
        cpy boxx0
        dey
        bcc +
        cpy boxx1
        bcs +
        lda ncol,y
        bne nputc
+       lda #WHITE
        bne nputc
+       cmp #4
        lda ncol,y
        bcc nputc
        lda bcol,y
nputc   sta ncolr
        jsr nptr
        ldy #0
        jsr ncell
        iny
        jsr ncell
        lda nrow
        cmp #NROWS-1
        beq +
        ldy #40
        jsr ncell
        iny
        jsr ncell
+       rts

ncell   lda nchr
        sta (ptr),y
        inc nchr
        lda ptr+1
        sta ptr2+1
        clc
        adc #>(col-scr)
        sta ptr2+1
        lda ncolr
        sta (ptr2),y
        lda ptr+1
        adc #>(cover-scr)
        sta ptr2+1
        lda #1
        sta (ptr2),y
        rts

nptr    lda nrow
        asl
        tay
        lda rowlo,y
        clc
        adc nx,x
        sta ptr
        sta ptr2
        lda rowhi,y
        adc #0
        sta ptr+1
        rts

nerase  jsr nptr                ; what was behind it comes back
        ldy #0
        jsr nback
        iny
        jsr nback
        lda nrow
        cmp #NROWS-1
        beq +
        ldy #40
        jsr nback
        iny
        jsr nback
+       rts

nback   lda ptr+1
        clc
        adc #>(back-scr)
        sta ptr2+1
        lda (ptr2),y
        sta (ptr),y
        lda ptr+1
        adc #>(bckcol-scr)
        sta ptr2+1
        lda (ptr2),y
        pha
        lda ptr+1
        adc #>(col-scr)
        sta ptr2+1
        pla
        sta (ptr2),y
        lda ptr+1
        clc
        adc #>(cover-scr)
        sta ptr2+1
        lda #0
        sta (ptr2),y
        rts

nzone   .byte 0,8,16,24,32
ntimes  .byte NROWS*range(NDROPS)
nx      .fill NDROPS, 0             ; column
nhd     .fill NDROPS, 0             ; head and tail, in rows of 2
ntl     .fill NDROPS, 0
ncn     .fill NDROPS, 0             ; frames until the next step
nsp     .fill NDROPS, 0
nrow    .byte 0
nall    .byte 0
nchr    .byte 0
ncolr   .byte 0

; ============================================================
;  generated code per row, far and mid layer.  X = column
; ============================================================
put     .macro                  ; row: character in A
        sta back+(\1)*40,x
        ldy cover+(\1)*40,x
        bne +
        sta scr+(\1)*40,x
+
        .endmacro

paint   .macro                  ; row: colour in A
        sta bckcol+(\1)*40,x
        ldy cover+(\1)*40,x
        bne +
        sta col+(\1)*40,x
+
        .endmacro

colour  .macro                  ; row, colour table per column
        .if \1 >= 0 && \1 < ROWS
        lda \2,x
        #paint \1
        .endif
        .endmacro

glyph   .macro                  ; row, table: new letter
        .if \1 < ROWS
        inc gi
        ldy gi
        lda \2,y
        #put \1
        .endif
        .endmacro

dim     .macro                  ; row: next brightness level
        .if \1 >= 0 && \1 < ROWS
        ldy back+(\1)*40,x
        lda dimtab,y
        #put \1
        .endif
        .endmacro

wipe    .macro
        .if \1 >= 0 && \1 < ROWS
        lda #EMPTY
        #put \1
        .endif
        .endmacro

; mid: white, light tint, dark tint
hb      .bfor r in range(HMAX)
        #glyph r, glyphs
        .if r < ROWS
        lda #WHITE
        #paint r
        .endif
        #colour r-1, ncol
        #colour r-4, bcol
        rts
        .endfor
; far: small letters in the dark tint, soon at 50%
hd      .bfor r in range(HMAX)
        #glyph r, farglyph
        #colour r, bcol
        #dim r-2
        rts
        .endfor

tb      .bfor r in range(TMAX)
        #dim r
        #dim r-3
        #wipe r-6
        rts
        .endfor
td      .bfor r in range(TMAX)
        #wipe r
        rts
        .endfor

; --- tables: index = position + kind (0/32) --------------------
        .align 256
headlo  .for r in range(HMAX)
        .byte <hb[r]
        .endfor
        .fill 32-HMAX
        .for r in range(HMAX)
        .byte <hd[r]
        .endfor
        .fill 32-HMAX
headhi  .for r in range(HMAX)
        .byte >hb[r]
        .endfor
        .fill 32-HMAX
        .for r in range(HMAX)
        .byte >hd[r]
        .endfor
        .fill 32-HMAX
taillo  .for r in range(TMAX)
        .byte <tb[r]
        .endfor
        .fill 32-TMAX
        .for r in range(TMAX)
        .byte <td[r]
        .endfor
        .fill 32-TMAX
tailhi  .for r in range(TMAX)
        .byte >tb[r]
        .endfor
        .fill 32-TMAX
        .for r in range(TMAX)
        .byte >td[r]
        .endfor
        .fill 32-TMAX

mask2   .byte $a6,$59,$ca,$35,$9a,$65,$53,$ac

        .cerror * > lglyph, "program too big"
