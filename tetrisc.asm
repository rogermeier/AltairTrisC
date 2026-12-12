;;
;; TETRIS for ALTAIR 8800  --  ANSI Color Version
;; -----------------------------------------------
;;
;; Original code:
;;   MIT License
;;   Copyright (c) 2022 Paul Hatchman
;;
;; ANSI color additions:
;;   Roger Meier
;;   Based on the original tetris.asm by Paul Hatchman.
;;   Modified for ANSI/VT100 color terminals and asm8080 assembler
;;   (https://github.com/begoon/asm8080).
;;
;; Changes from original:
;;   - Removed CPM and DAZZLER conditional-assembly blocks.
;;     Targets bare-metal Altair 8800 (ORG 0000h, HLT on exit).
;;   - Replaced IF/ENDIF conditional syntax with unconditional code
;;     so the file assembles cleanly under asm8080 (Intel syntax).
;;   - Added ANSI VT100 color output:
;;       * Each tetromino shape character is wrapped in an ANSI
;;         color-select / color-reset escape sequence.
;;       * Arena frame characters ( | [ = ] ) are drawn in bright green.
;;       * Cleared rows ( - ) flash white.
;;       * Score label and digits are drawn in bright cyan.
;;   - Classic Tetris Guideline piece colors (best approximation with
;;     the 8 standard ANSI background colors):
;;         Z  (#)  Red         ESC[41m
;;         S  (*)  Green       ESC[42m
;;         L  (@)  Yellow      ESC[43m (closest to orange available)
;;         J  (+)  Blue        ESC[44m
;;         T  (X)  Magenta     ESC[45m
;;         I  (H)  Cyan        ESC[46m
;;         O  (O)  White       ESC[47m (distinct from L's yellow)
;;   - Score display uses ANSI bright-cyan (ESC[1;36m).
;;   - All VT100 control strings use outstrsio so they bypass the
;;     color wrapper and reach the terminal unmodified.
;;   - Serial I/O works with either the 88-SIO or the 88-2SIO. The
;;     card is selected at start-up from sense-switch bit 0 (port FFh).
;;
;; Controls:
;;   W or Up Arrow    - Rotate clockwise
;;   A or Left Arrow  - Move left
;;   D or Right Arrow - Move right
;;   S or Down Arrow  - Soft drop
;;   SPACE            - Hard drop
;;   ESC              - Pause / resume
;;   Q                - Quit (from start screen)
;;   S                - Start (from start screen)
;;
;; Serial port: MITS 88-SIO or 88-2SIO, chosen by the sense switches
;;   Read once at start-up from port FFh, bit 0 of the sense switches:
;;     0 = 88-SIO   status port 00h (active LOW: bit 7 = 0 ready to send,
;;                  bit 0 = 0 character waiting), data port 01h
;;     1 = 88-2SIO  status port 10h (active HIGH: bit 1 = TDRE,
;;                  bit 0 = RDRF), data port 11h
;;   Set the switches BEFORE starting the program.
;;

; -------------------------------------------------------
; Serial ports. The card is picked at start-up from the sense
; switches (see the routines under "Serial I/O" below).
; -------------------------------------------------------
SENSE		EQU	0FFh		; sense-switch input port; bit 0 selects card

; MITS 88-2SIO (MC6850 ACIA), active-high status
SIO2STAT	EQU	10h		; status port
SIO2DATA	EQU	11h		; data port
SIO2READY	EQU	02h		; TDRE: bit 1 set = ready to transmit
SIO2AVAIL	EQU	01h		; RDRF: bit 0 set = data received

; MITS 88-SIO, active-low status
SIO1STAT	EQU	00h		; status port
SIO1DATA	EQU	01h		; data port
SIO1BUSY	EQU	80h		; bit 7 = 1: transmitter busy (0 = ready)
SIO1NODATA	EQU	01h		; bit 0 = 1: no character (0 = character waiting)

; -------------------------------------------------------
; Arena (Playing Field) dimensions
; -------------------------------------------------------
ARENAW		EQU	10		; 10 blocks wide
ARENADN		EQU	15		; Offset to next row in arena.
					; = ARENAW + 5 side/padding chars + null
					; Each row: ' |' + 10 cells + '| ' + null = 15 bytes
ARENAH		EQU	20		; 20 rows tall
ARENALST	EQU	(ARENADN*(ARENAH-1) + 2)
					; byte offset to first playfield col of last row

; Arena screen position (row 2, col 0)
ARENAY		EQU	2
ARENAX		EQU	0
MINUSARENAY	EQU	0FEh		; two's-complement of ARENAY (= -2)
MINUSARENAX	EQU	000h		; two's-complement of ARENAX (= 0)

; Spawn position: row 2, col 6  (I-piece: col 5)
SPAWNYX		EQU	0206h

; -------------------------------------------------------
; Game speed constants
; -------------------------------------------------------
SPEEDINIT	EQU	0		; initial drop speed counter
SPEEDINC	EQU	1		; speed increment per locked piece (power of 2)
HDSCORE		EQU	2		; score per hard-drop row
SDSCORE		EQU	1		; score per soft-drop row

; -------------------------------------------------------
; ANSI escape character
; -------------------------------------------------------
ESC		EQU	01Bh		; ASCII ESC = 27

; -------------------------------------------------------
; Entry point
; -------------------------------------------------------
		ORG	0000h

		LXI	H, 0
		DAD	SP		; capture CPM/BIOS stack (if any)
		SHLD	stacko
		LXI	SP, stack	; set our own stack

		; Pick the serial card from sense-switch bit 0.
		; The vectors below default to the 88-2SIO routines;
		; for the 88-SIO we patch their JMP targets.
		IN	SENSE
		ANI	01h
		JNZ	sioset		; 1 = 88-2SIO: keep the defaults
		LXI	H, sio1tx
		SHLD	siotx+1
		LXI	H, sio1avail
		SHLD	sioavail+1
		LXI	H, sio1rx
		SHLD	siorx+1
sioset:
		LXI	H, invis	; hide cursor
		CALL	outstrsio

; -------------------------------------------------------
; nwgame - start / restart a game
; -------------------------------------------------------
nwgame:		LXI	H, clr		; clear screen
		CALL	outstrsio
		LXI	D, 0000h
		CALL	csrpossio	; cursor to 0,0
		LXI	H, scrstr	; print "SCORE:"
		CALL	outstrsio
		MVI	A, 0
		STA	score		; reset score
		STA	score+1
		STA	score+2
		STA	nrclr		; reset cleared-row count
		CALL	displayscore
		CALL	drawarena
		CALL	displaycontrols

; -------------------------------------------------------
; wait4s - wait for S (start) or Q (quit)
; -------------------------------------------------------
wait4s:
		LXI	H, seed1	; randomise seed while waiting
		MVI	A, 1
		ADD	M
		MOV	M, A
		INX	H
		MVI	A, 0
		ADC	M
		MOV	M, A
		CALL	inkey		; get key (cursor keys decoded)
		JZ	wait4s
		CPI	'S'
		JNZ	wait4q
		LXI	H, clr		; clear screen before game starts
		CALL	outstrsio
		LXI	D, 0000h
		CALL	csrpossio
		LXI	H, scrstr
		CALL	outstrsio
		CALL	displayscore
		CALL	drawarena	; draw clean arena
		LDA	seed1
		ORA	A
		JNZ	gameloop
		INR	A
		STA	seed1
		JMP	gameloop

wait4q:		CPI	'Q'
		JNZ	wait4s
		JMP	done

; -------------------------------------------------------
; gameloop - main game loop
; -------------------------------------------------------
gameloop:
		LDA	nrclr
		ORA	A
		JZ	nodrop
		CALL	delay
		CALL	droprows
nodrop:		CALL	spawnshape

iploop:		LDA	updscr
		ORA	A
		JZ	skpscr
		CALL	displayscore
		XRA	A
		STA	updscr
skpscr:		CALL	inputdelay
		JC	lock
		CALL	movdown
		JC	lock
		JMP	iploop

lock:		LDA	shapy
		CPI	ARENAY
		JZ	over
		CALL	lockshape
		CALL	checkrows
		JMP	gameloop

over:		LHLD	anyyx
		XCHG
		CALL	csrpossio
		LXI	H, anystr
		CALL	outstrsio
		MVI	A, SPEEDINIT
		STA	speed
		CALL	delay
		CALL	delay
		CALL	delay
		CALL	inflush
overlp:		CALL	inkey		; wait for any key (flush cursor sequences)
		JZ	overlp
		CALL	cleararena
		JMP	nwgame

done:		CALL	inflush
		LXI	H, colreset	; reset all colors before exit
		CALL	outstrsio
		LXI	H, vis
		CALL	outstrsio
		LXI	H, clr
		CALL	outstrsio
		HLT

; ================================================================
;;  Shape Drawing and Manipulation Subroutines
; ================================================================

; -------------------------------------------------------
; prepshape - set 'shape' pointer from shapno + shapo
; -------------------------------------------------------
prepshape:
		LDA	shapno
		ADD	A		; *2 for word offset
		MVI	B, 0
		MOV	C, A
		LXI	H, shaptbl
		DAD	B
		MOV	E, M
		INX	H
		MOV	D, M
		XCHG
		LXI	B, 10h		; 16 bytes per orientation
		LDA	shapo
psori:		CPI	0
		JZ	psnx
		DAD	B
		DCR	A
		JMP	psori
psnx:		SHLD	shape
		RET

; -------------------------------------------------------
; spawnshape - spawn a random shape at the top
; -------------------------------------------------------
spawnshape:
ssrnd:		CALL	random
		ANI	7
		CPI	7
		JZ	ssrnd
		STA	shapno
		XRA	A
		STA	shapo
		CALL	prepshape

		LXI	H, SPAWNYX
		LDA	shapno
		CPI	5		; I-piece: shift 1 left
		DCR	L
		SHLD	shapx

		CALL	setarenaptr
		CALL	drawshape
		RET

; -------------------------------------------------------
; drawshape - draw the current shape on screen
; -------------------------------------------------------
drawshape:
		LHLD	shapx
		XCHG			; D=row, E=col
		CALL	csrpos

		LHLD	araptr
		XCHG
		LHLD	shape
		CALL	drawline

		INX	H
		XCHG
		LXI	B, ARENADN-3
		DAD	B
		XCHG
		CALL	drawline

		INX	H
		XCHG
		LXI	B, ARENADN-3
		DAD	B
		XCHG
		CALL	drawline

		INX	H
		XCHG
		LXI	B, ARENADN-3
		DAD	B
		XCHG
		CALL	drawline

		RET

; -------------------------------------------------------
; drawline - draw 1 shape row (4 chars), color each cell
; HL = shape pointer, DE = arena pointer
; -------------------------------------------------------
drawline:
		MOV	A, M
		CPI	' '
		JNZ	dl1
		LDAX	D
dl1:		MOV	B, A
		PUSH	H		; save shape ptr (outchcol clobbers HL)
		CALL	outchcol	; colored output
		POP	H		; restore shape ptr

		INX	H
		INX	D
		MOV	A, M
		CPI	' '
		JNZ	dl2
		LDAX	D
dl2:		MOV	B, A
		PUSH	H
		CALL	outchcol
		POP	H

		INX	H
		INX	D
		MOV	A, M
		CPI	' '
		JNZ	dl3
		LDAX	D
dl3:		MOV	B, A
		PUSH	H
		CALL	outchcol
		POP	H

		INX	H
		INX	D
		MOV	A, M
		CPI	' '
		JNZ	dl4
		LDAX	D
dl4:		MOV	B, A
		PUSH	H
		CALL	outchcol
		POP	H

		PUSH	H
		PUSH	D
		CALL	csrdownback
		POP	D
		POP	H
		RET

; -------------------------------------------------------
; csrdownback - move cursor down 1, back 4
; -------------------------------------------------------
csrdownback:
		LXI	H, dwn
		CALL	outstr
		LXI	H, bw4
		CALL	outstr
		RET

; -------------------------------------------------------
; eraseshape - erase current shape (redraw arena background)
; -------------------------------------------------------
eraseshape:
		LHLD	shapx
		XCHG
		CALL	csrpos

		LHLD	araptr
		CALL	eraseline

		LXI	D, ARENADN-3
		DAD	D
		CALL	eraseline

		LXI	D, ARENADN-3
		DAD	D
		CALL	eraseline

		LXI	D, ARENADN-3
		DAD	D
		CALL	eraseline

		RET

; -------------------------------------------------------
; eraseshapetop - erase only the top row of the shape
; -------------------------------------------------------
eraseshapetop:
		LHLD	shapx
		XCHG
		CALL	csrpos
		LHLD	araptr
		CALL	eraseline
		RET

; -------------------------------------------------------
; eraseline - draw 4 arena background chars (with color)
; HL = arena pointer
; -------------------------------------------------------
eraseline:
		MOV	B, M
		PUSH	H		; save arena ptr (outchcol clobbers HL)
		CALL	outchcol
		POP	H		; restore arena ptr

		INX	H
		MOV	B, M
		PUSH	H
		CALL	outchcol
		POP	H

		INX	H
		MOV	B, M
		PUSH	H
		CALL	outchcol
		POP	H

		INX	H
		MOV	B, M
		PUSH	H
		CALL	outchcol
		POP	H

		PUSH	H
		CALL	csrdownback
		POP	H
		RET

; -------------------------------------------------------
; lockshape - copy current shape into arena
; -------------------------------------------------------
lockshape:
		LHLD	shape
		XCHG
		LHLD	araptr

		MVI	B, 4
		MOV	C, B
		JMP	lscpy
lsinc:		INX	H
		INX	D
lscpy:		LDAX	D
		CPI	' '
		JZ	lsskip
		MOV	M, A
lsskip:		DCR	B
		JNZ	lsinc
		MVI	B, 4
		DCR	C
		JZ	lsspd
		MOV	A, C
		LXI	B, ARENADN-3
		DAD	B
		MVI	B, 4
		MOV	C, A
		INX	D
		JMP	lscpy
lsspd:		LXI	H, speed
		MOV	A, M
		CPI	0FFh
		JZ	lsdon
		MVI	A, SPEEDINC
		ADD	M
		MOV	M, A
		JNZ	lsdon
		DCR	A
		MOV	M, A
lsdon:		RET

; -------------------------------------------------------
; kickshape - wall-kick on rotation collision
; -------------------------------------------------------
kickshape:
		LDA	shapno
		CPI	4
		JNC	ksnext
		LDA	shapo
		CPI	0
		JNZ	ks1
		LXI	H, shapx
		DCR	M
		JMP	ksdone
ks1:		CPI	1
		JNZ	ks2
		LXI	H, shapy
		DCR	M
		JMP	ksdone
ks2:		CPI	2
		JNZ	ks3
		LXI	H, shapx
		INR	M
		JMP	ksdone
ks3:		LXI	H, shapy
		INR	M
		JMP	ksdone
ksnext:		MVI	B, 0
		LDA	shapo
		CPI	0
		JNZ	ks51
		LDA	clsnx
		MOV	C, A
		LXI	H, kick1
		DAD	B
		LDA	shapx
		ADD	M
		STA	shapx
		JMP	ksdone
ks51:		CPI	1
		JNZ	ks52
		LDA	clsny
		MOV	C, A
		LXI	H, kick1
		DAD	B
		LDA	shapy
		ADD	M
		STA	shapy
		JMP	ksdone
ks52:		CPI	2
		JNZ	ks53
		LDA	clsnx
		MOV	C, A
		LXI	H, kick2
		DAD	B
		LDA	shapx
		ADD	M
		STA	shapx
		JMP	ksdone
ks53:		LDA	clsny
		MOV	C, A
		LXI	H, kick2
		DAD	B
		LDA	shapy
		ADD	M
		STA	shapy
ksdone:		RET

; ================================================================
;;  Shape Movement Subroutines
; ================================================================

; -------------------------------------------------------
; rotcw - rotate shape clockwise
; -------------------------------------------------------
rotcw:
		LDA	shapo
		STA	tmp
		INR	A
		CPI	4
		JNZ	rlnxt
		XRA	A
rlnxt:		STA	shapo
		CALL	prepshape
		CALL	collischeck
		JNC	rldraw
		LHLD	shapx
		SHLD	tmpptr
		CALL	kickshape
		CALL	setarenaptr
		CALL	collischeck
		JNC	rldraw
		LDA	tmp
		STA	shapo
		LHLD	tmpptr
		SHLD	shapx
		CALL	prepshape
		CALL	setarenaptr
rldraw:		CALL	drawshape
		RET

; -------------------------------------------------------
; movleft - move shape one column left
; -------------------------------------------------------
movleft:
		CALL	eraseshape
		LXI	H, shapx
		DCR	M
		CALL	setarenaptr
		CALL	collischeck
		JNC	mlnocl
		LXI	H, shapx
		INR	M
		CALL	setarenaptr
mlnocl:		CALL	drawshape
		RET

; -------------------------------------------------------
; movright - move shape one column right
; -------------------------------------------------------
movright:
		CALL	eraseshape
		LXI	H, shapx
		INR	M
		CALL	setarenaptr
		CALL	collischeck
		JNC	mrnocl
		LXI	H, shapx
		DCR	M
		CALL	setarenaptr
mrnocl:		CALL	drawshape
		RET

; -------------------------------------------------------
; movdown - move shape one row down
; Returns: CY=1 if locked, CY=0 if moved
; -------------------------------------------------------
movdown:
		CALL	eraseshapetop
		LXI	H, shapy
		INR	M
		CALL	setarenaptr
		CALL	collischeck
		JNC	mdnocl
		LXI	H, shapy
		DCR	M
		CALL	setarenaptr
		CALL	drawshape
		XRA	A
		CMC
		RET
mdnocl:		CALL	drawshape
		XRA	A
		RET

; -------------------------------------------------------
; collischeck - check shape vs arena for collision
; Returns: CY=1 collision, CY=0 clear
; -------------------------------------------------------
collischeck:
		LHLD	shape
		XCHG
		LHLD	araptr

		MVI	B, 4
		MOV	C, B
		JMP	ccchk
ccinc:		INX	H
		INX	D
ccchk:		LDAX	D
		CPI	' '
		JZ	ccnxt
		MOV	A, M
		CPI	' '
		JZ	ccnxt
		JMP	cccln
ccnxt:		DCR	B
		JNZ	ccinc
		MVI	B, 4
		DCR	C
		JZ	ccdon
		MOV	A, C
		LXI	B, ARENADN-3
		DAD	B
		MVI	B, 4
		MOV	C, A
		INX	D
		JMP	ccchk
cccln:		MOV	A, B
		STA	clsnx
		MOV	A, C
		STA	clsny
		XRA	A
		CMC
		RET
ccdon:		XRA	A
		RET

; ================================================================
;;  Arena Subroutines
; ================================================================

; -------------------------------------------------------
; setarenaptr - calculate araptr from shapx/shapy
; -------------------------------------------------------
setarenaptr:
		LXI	H, arena
		LXI	B, ARENADN
		LDA	shapy
		ADI	MINUSARENAY
sarow:		JZ	sacol
		DAD	B
		DCR	A
		JMP	sarow
sacol:		LDA	shapx
		ADI	MINUSARENAX
		MOV	C, A
		DAD	B		; B already 0 from LXI B,ARENADN above? No.
					; After sarow B=ARENADN high byte (0 since ARENADN<256)
		SHLD	araptr
		RET

; -------------------------------------------------------
; drawarena - draw entire arena with colored frame
; -------------------------------------------------------
drawarena:
		MVI	D, ARENAY
		MVI	E, ARENAX
		CALL	csrpos
		MOV	A, D
		STA	tmp
		LXI	H, arena
daloop:		CALL	outstrcolor	; colored arena-line output
		LDA	tmp
		INR	A
		CPI	ARENAH+ARENAY+2
		JZ	dadone
		STA	tmp
		INX	H		; past the null
		MOV	D, A
		MVI	E, ARENAX
		PUSH	H
		CALL	csrpos
		POP	H
		JMP	daloop
dadone:		RET

; -------------------------------------------------------
; drawarenaline - draw one arena row with color
; D = arena row, HL = pointer to that row's string
; -------------------------------------------------------
drawarenaline:
		MVI	E, ARENAX
		MOV	A, D
		ADI	ARENAY
		MOV	D, A
		PUSH	H
		CALL	csrpos
		POP	H
		CALL	outstrcolor
		RET

; -------------------------------------------------------
; cleararena - blank the playfield (spaces)
; -------------------------------------------------------
cleararena:
		LXI	H, arena+2
		MVI	C, ARENAH
		MVI	B, ARENAW
		MVI	A, ' '
		LXI	D, 5
caloop:		MOV	M, A
		DCR	B
		INX	H
		JNZ	caloop
		DAD	D
		MVI	B, ARENAW
		DCR	C
		JNZ	caloop
		RET

; -------------------------------------------------------
; checkrows - detect and mark full rows
; -------------------------------------------------------
checkrows:
		XRA	A
		MOV	D, A
		STA	nrclr
		LXI	H, arena+2
crckrw:		LXI	B, ARENAW
		MVI	A, ' '
crchk:		CMP	M
		JZ	crnxrw
		INX	H
		DCR	C
		JNZ	crchk
crfuln:		LDA	nrclr
		INR	A
		STA	nrclr
		LXI	B, -ARENAW
		DAD	B
		LXI	B, ARENAW
		MVI	A, '-'
crmark:		MOV	M, A
		INX	H
		DCR	C
		JNZ	crmark
		PUSH	H
		PUSH	B
		PUSH	D
		LXI	B, -(ARENAW+2)
		DAD	B
		CALL	drawarenaline
		POP	D
		POP	B
		POP	H
crnxrw:		DAD	B
		LXI	B, 5
		DAD	B
		INR	D
		MVI	A, '='
		CMP	M
		JZ	crscor
		JMP	crckrw
crscor:		LDA	nrclr
		ORA	A
		JZ	crdone
		CALL	calcscore
crdone:		RET

; -------------------------------------------------------
; droprows - remove cleared rows, drop rest down
; -------------------------------------------------------
droprows:
		LXI	H, arena+ARENALST
		SHLD	rowdst
		SHLD	rowsrc
		MVI	B, ARENAH
		MVI	A, 0
		STA	nrclr
drcmp:		MVI	A, '-'
		CMP	M
		JNZ	drnxt
		LXI	H, nrclr
		INR	M
		JMP	drdecs
drnxt:		LDA	nrclr
		ORA	A
		JZ	drdecd
		CALL	copyrow
drdecd:		LXI	D, -ARENADN
		LHLD	rowdst
		DAD	D
		SHLD	rowdst
drdecs:		LXI	D, -ARENADN
		LHLD	rowsrc
		DAD	D
		SHLD	rowsrc
		DCR	B
		JZ	drtop
		JMP	drcmp
drtop:		LXI	H, nrclr
		MOV	B, M
		LXI	H, blnkrw
		SHLD	rowsrc
drtopl:		CALL	copyrow
		LXI	D, -ARENADN
		LHLD	rowdst
		DAD	D
		SHLD	rowdst
		DCR	B
		JNZ	drtopl
		LXI	H, nrclr
		MVI	M, 0
		CALL	drawarena
		RET

; -------------------------------------------------------
; copyrow - copy ARENAW bytes from rowsrc to rowdst
; -------------------------------------------------------
copyrow:
		LHLD	rowsrc
		XCHG
		LHLD	rowdst
		MVI	C, ARENAW
crloop:		LDAX	D
		MOV	M, A
		DCR	C
		INX	D
		INX	H
		JNZ	crloop
		RET

; ================================================================
;;  Input / Output Subroutines
; ================================================================

; -------------------------------------------------------
; inputdelay - process input for one game tick
; Returns CY=1 if collision (soft/hard drop)
; -------------------------------------------------------
inputdelay:
		XRA	A
		MOV	B, A
		LXI	H, speed
		MOV	C, M
idwait:		INR	B
		JNZ	idwait
		INR	C
		JZ	iddone
		CALL	inkey		; get key (cursor keys decoded)
		JZ	idwait
		CPI	'W'
		JNZ	id1
		PUSH	B
		CALL	rotcw
		POP	B
		JMP	idwait
id1:		CPI	'A'
		JNZ	id2
		PUSH	B
		CALL	movleft
		POP	B
		JMP	idwait
id2:		CPI	'D'
		JNZ	id3
		PUSH	B
		CALL	movright
		POP	B
		JMP	idwait
id3:		CPI	'S'
		JNZ	id4
		PUSH	B
		CALL	addsdscore
		CALL	movdown
		POP	B
		JC	idcoll
		JMP	inputdelay
id4:		CPI	' '
		JNZ	id5
idhdrp:		CALL	movdown
		JC	idcoll
		CALL	addhdscore
		INR	C
		MVI	B, 0
idhdwt:		INR	B
		JNZ	idhdwt
		JMP	idhdrp
id5:		CPI	27		; ESC = pause?
		JNZ	idwait		; unknown key: ignore
		; Pause: spin until ESC pressed again
idpause:	CALL	inkey
		JZ	idpause
		CPI	27
		JNZ	idpause		; wait for ESC to unpause
		JMP	idwait
idcoll:		RET
iddone:		XRA	A
		RET

; -------------------------------------------------------
; delay - half-tick delay (no input processing)
; -------------------------------------------------------
delay:
		XRA	A
		MOV	B, A
		LDA	speed
		RAR
		MOV	C, A
dlwait:		INR	B
		JNZ	dlwait
		INR	C
		JNZ	dlwait
		RET

; ================================================================
;;  Serial I/O
; ================================================================

; -------------------------------------------------------
; outstr / outstrsio - output null-terminated string
; Used for VT100 control sequences (NOT colorized).
; HL = pointer to string
; -------------------------------------------------------
outstr:
outstrsio:
		MOV	A, M
		CPI	0
		RZ			; end of string
		CALL	siotx		; wait until ready, send A
		INX	H
		JMP	outstrsio

; -------------------------------------------------------
; outch / outchsio - output single char (no color)
; B = char to output
; -------------------------------------------------------
outch:
outchsio:
		MOV	A, B
		JMP	siotx		; wait until ready, send A

; -------------------------------------------------------
; outchcol - output single char with ANSI color
; B = character to output
; Looks up color for the character, emits ESC sequence,
; outputs the char, then resets to default color.
; -------------------------------------------------------
outchcol:
		MOV	A, B
		; Dispatch on character type
		CPI	' '
		JZ	occ_space
		CPI	'#'		; Z-piece
		JZ	occ_z
		CPI	'*'		; S-piece
		JZ	occ_s
		CPI	'@'		; L-piece
		JZ	occ_l
		CPI	'+'		; J-piece
		JZ	occ_j
		CPI	'X'		; T-piece
		JZ	occ_t
		CPI	'H'		; I-piece
		JZ	occ_i
		CPI	'O'		; O-piece
		JZ	occ_o
		CPI	'|'		; arena wall
		JZ	occ_wall
		CPI	'['		; arena bottom-left
		JZ	occ_wall
		CPI	']'		; arena bottom-right
		JZ	occ_wall
		CPI	'='		; arena floor
		JZ	occ_wall
		CPI	'-'		; cleared row
		JZ	occ_clear
		; Default: output with no color change
		CALL	outchsio
		RET

occ_space:	; blank cell: just output a space (no color)
		CALL	outchsio
		RET

; Piece cells: output a space on colored background (block fill)
occ_z:		LXI	H, col_z
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_s:		LXI	H, col_s
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_l:		LXI	H, col_l
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_j:		LXI	H, col_j
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_t:		LXI	H, col_t
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_i:		LXI	H, col_i
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_o:		LXI	H, col_o
		CALL	outstrsio
		MVI	B, ' '
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_wall:	LXI	H, col_wall
		CALL	outstrsio
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

occ_clear:	LXI	H, col_clear
		CALL	outstrsio
		CALL	outchsio
		LXI	H, colreset
		CALL	outstrsio
		RET

; -------------------------------------------------------
; outstrcolor - output null-terminated string with per-char color.
; Used by drawarena/drawarenaline so the frame chars are colored.
; HL = pointer to string. Advances HL past the null on return
; (same contract as outstr, so daloop's INX H works correctly).
; -------------------------------------------------------
outstrcolor:
		MOV	A, M
		CPI	0
		JZ	oscret
		MOV	B, A
		PUSH	H		; save arena string pointer
		CALL	outchcol	; clobbers HL with color strings
		POP	H		; restore arena string pointer
		INX	H		; advance to next character
		JMP	outstrcolor
oscret:		RET

; -------------------------------------------------------
; inch - non-blocking read from serial
; Returns A=0 if no char, A=char if available
; -------------------------------------------------------
inch:		CALL	sioavail	; Z=1: nothing waiting (A=0)
		RZ
		JMP	siorx		; A = char (Z=0 still set)

; -------------------------------------------------------
; inkey - non-blocking read, with VT100 cursor-key decoding.
; Returns: A = key (uppercase), Z=1 if no key pressed.
; Cursor keys (ESC [ A/B/C/D) are mapped to W/S/D/A.
; -------------------------------------------------------
; -------------------------------------------------------
; inkey_twait - timed wait for one serial byte.
; Spins up to ~64K iterations (a few ms at 2MHz) for data.
; Returns: A=byte, Z=0 if data arrived;
;          A=0,   Z=1 if timeout (no data).
; Preserves DE.  Clobbers BC.
; -------------------------------------------------------
inkey_twait:	LXI	B, 0		; 16-bit timeout counter (wraps: 0=65536)
iktwlp:		CALL	sioavail
		JNZ	iktwgot		; data arrived
		DCX	B
		MOV	A, B
		ORA	C
		JNZ	iktwlp		; keep waiting
		XRA	A		; timeout: return Z=1, A=0
		RET
iktwgot:	CALL	siorx		; got byte
		ORA	A		; ensure Z=0
		RET

; -------------------------------------------------------
; inkey - non-blocking read, with VT100 cursor-key decoding.
; Returns: A = key (uppercase), Z=1 if no key pressed.
; Cursor keys (ESC [ A/B/C/D) are mapped to W/S/D/A.
; A bare ESC (no sequence following within timeout) returns
; Z=1 (ignored), so ESC alone does not pause the game.
; -------------------------------------------------------
inkey:		CALL	inch		; get a byte (non-blocking)
		JZ	inkey_ret	; Z=1: no char, return 0
		CPI	27		; ESC?
		JNZ	inkey_up	; not ESC: uppercase and return
		; Got ESC -- timed wait for '[' (cursor-key sequence)
		CALL	inkey_twait	; read second byte with timeout
		JZ	inkey_esc	; timeout: bare ESC, return 27
		CPI	'['		; standard CSI cursor key?
		JNZ	inkey_up	; not '[' (e.g. ESC O): return uppercased
		CALL	inkey_twait	; read third byte (arrow letter)
		JZ	inkey_ret	; timeout: incomplete ESC[, ignore
inkey_map:	; Map VT100 final byte to game key
		CPI	'A'		; Up arrow    -> Rotate (W)
		JNZ	ik1
		MVI	A, 'W'
		ORA	A		; clear Z
		RET
ik1:		CPI	'B'		; Down arrow  -> Soft drop (S)
		JNZ	ik2
		MVI	A, 'S'
		ORA	A
		RET
ik2:		CPI	'C'		; Right arrow -> Move right (D)
		JNZ	ik3
		MVI	A, 'D'
		ORA	A
		RET
ik3:		CPI	'D'		; Left arrow  -> Move left (A)
		JNZ	inkey_up
		MVI	A, 'A'
		ORA	A
		RET
inkey_esc:	MVI	A, 27		; bare ESC: return 27, Z=0
		ORA	A
		RET
inkey_up:	; Uppercase and return (non-ESC path)
		CALL	toupper
inkey_ret:	RET			; Z reflects last ORA/XRA/inch result

; -------------------------------------------------------
; inflush - flush serial input buffer
; -------------------------------------------------------
inflush:
		CALL	sioavail
		RZ
		CALL	siorx
		JMP	inflush

; -------------------------------------------------------
; Card-specific serial routines.
; The three entry points below are JMP stubs. They point at the
; 88-2SIO routines by default and are re-pointed at the 88-SIO
; routines at start-up when the sense switches select that card.
; All three preserve every register except A and the flags.
;
;   siotx    - wait until the transmitter is ready, then send A
;   sioavail - Z=1 (A=0) if no character is waiting, Z=0 if one is
;   siorx    - read the waiting character into A
; -------------------------------------------------------
siotx:		JMP	sio2tx
sioavail:	JMP	sio2avail
siorx:		JMP	sio2rx

; --- 88-2SIO (active-high status) ---
sio2tx:		PUSH	PSW		; save the character
sio2txw:	IN	SIO2STAT
		ANI	SIO2READY
		JZ	sio2txw		; bit 1 = 0: still busy
		POP	PSW
		OUT	SIO2DATA
		RET
sio2avail:	IN	SIO2STAT
		ANI	SIO2AVAIL	; Z=1 if bit 0 = 0 (nothing waiting)
		RET
sio2rx:		IN	SIO2DATA
		RET

; --- 88-SIO (active-low status) ---
sio1tx:		PUSH	PSW		; save the character
sio1txw:	IN	SIO1STAT
		ANI	SIO1BUSY
		JNZ	sio1txw		; bit 7 = 1: still busy
		POP	PSW
		OUT	SIO1DATA
		RET
sio1avail:	IN	SIO1STAT
		ANI	SIO1NODATA	; bit 0 = 1 means nothing waiting
		XRI	SIO1NODATA	; invert: Z=1 if nothing waiting
		RET
sio1rx:		IN	SIO1DATA
		RET

; ================================================================
;;  Cursor Positioning
; ================================================================

; -------------------------------------------------------
; csrpos / csrpossio - position VT100 cursor to (D=row, E=col)
; -------------------------------------------------------
csrpos:
csrpossio:
		XRA	A
		MOV	B, A
		MOV	C, D
		LXI	H, hx2dec
		DAD	B
		DAD	B
		MOV	B, M
		INX	H
		MOV	C, M
		LXI	H, csr+2
		MOV	M, B
		INX	H
		MOV	M, C
		XRA	A
		MOV	B, A
		MOV	C, E
		LXI	H, hx2dec
		DAD	B
		DAD	B
		MOV	B, M
		INX	H
		MOV	C, M
		LXI	H, csr+5
		MOV	M, B
		INX	H
		MOV	M, C
		LXI	H, csr
		CALL	outstrsio
		RET

; -------------------------------------------------------
; displaycontrols - show key-help before game starts
; -------------------------------------------------------
displaycontrols:
		LHLD	ctrlxy
		XCHG
		CALL	csrpossio
		LXI	H, controls
dcloop:		XRA	A
		CMP	M
		JZ	dcdone
		CALL	outstrsio
		INR	D
		PUSH	H
		CALL	csrpossio
		POP	H
		INX	H
		JMP	dcloop
dcdone:		RET

; ================================================================
;;  Score Subroutines
; ================================================================

; -------------------------------------------------------
; calcscore - add BCD score for line clears
; A = number of lines cleared
; -------------------------------------------------------
calcscore:
		LXI	H, scrtbl-2
		MVI	B, 0
		MOV	C, A
		DAD	B
		DAD	B
		MOV	B, M
		INX	H
		MOV	C, M
		LXI	H, score
		MOV	A, M
		ADD	C
		DAA
		MOV	M, A
		INX	H
		MOV	A, M
		ADC	B
		DAA
		MOV	M, A
		INX	H
		MVI	A, 0
		ADC	M
		MOV	M, A
		LXI	H, updscr
		INR	M
		RET

; -------------------------------------------------------
; addhdscore - add hard-drop score (HDSCORE per row)
; -------------------------------------------------------
addhdscore:
		MVI	A, HDSCORE
		JMP	addscore

; -------------------------------------------------------
; addsdscore - add soft-drop score (SDSCORE per row)
; -------------------------------------------------------
addsdscore:
		MVI	A, SDSCORE
		JMP	addscore

; -------------------------------------------------------
; addscore - add A to 3-byte BCD score
; -------------------------------------------------------
addscore:
		LXI	H, score
		ADD	M
		DAA
		MOV	M, A
		INX	H
		MVI	A, 0
		ADC	M
		DAA
		MOV	M, A
		INX	H
		MVI	A, 0
		ADC	M
		DAA
		MOV	M, A
		LXI	H, updscr
		INR	M
		RET

; -------------------------------------------------------
; displayscore - display score in bright cyan
; -------------------------------------------------------
displayscore:
		LHLD	scoryx
		XCHG
		CALL	csrpossio
		; Select bright cyan for score digits
		LXI	H, col_score
		CALL	outstrsio
		LXI	H, score+2
		MVI	C, 3
dsnxt:		MOV	A, M
		ANI	0F0h
		RRC
		RRC
		RRC
		RRC
		ADI	'0'
		MOV	B, A
		CALL	outchsio
		MOV	A, M
		ANI	0Fh
		ADI	'0'
		MOV	B, A
		CALL	outchsio
		DCX	H
		DCR	C
		JNZ	dsnxt
		; Reset color after score
		LXI	H, colreset
		CALL	outstrsio
		RET

; ================================================================
;;  Utility Subroutines
; ================================================================

; -------------------------------------------------------
; toupper - convert A to uppercase
; -------------------------------------------------------
toupper:
		CPI	'a'
		JC	tudone
		CPI	'z'+1
		JNC	tudone
		SUI	'a'-'A'
tudone:		RET

; -------------------------------------------------------
; random - 8-bit PRNG (XorShift, by Patrik Rad)
; Output: A = random byte
; Seed must not be 0.
; https://worldofspectrum.org/forums/discussion/23070
; -------------------------------------------------------
seed1:		DW	0A281h
seed2:		DW	0C0DEh

random:
		LHLD	seed2
		XCHG
		LHLD	seed1
		MOV	A, H
		ADD	A
		XRA	H
		MOV	H, L
		MOV	L, D
		MOV	D, E
		MOV	E, A
		RAR
		XRA	E
		MOV	E, A
		MOV	A, D
		ADD	A
		ADD	A
		ADD	A
		XRA	D
		XRA	E
		MOV	E, A
		SHLD	seed1
		XCHG
		SHLD	seed2
		RET

; ================================================================
;;  Variables
; ================================================================
tmp:		DW	0
tmpptr:		DW	0
speed:		DB	SPEEDINIT
; "SCORE:" label in bright cyan: ESC[1;36m SCORE: ESC[0m
scrstr:		DB	27,91,49,59,51,54,109,' SCORE: ',27,91,48,109,0
scoryx:		DW	0007h		; score display: row 0, col 7
score:		DB	0,0,0		; 3 BCD bytes (6 BCD digits), low first
blnkrw:		DB	'          '	; 10 spaces: blank arena row
anyyx:		DW	1701h		; "PRESS ANY KEY" position: row 23, col 1
anystr:		DB	'PRESS ANY KEY',0
updscr:		DB	0		; non-zero = redraw score

; -------------------------------------------------------
; VT100 / ANSI control strings
; -------------------------------------------------------
; ESC[2J ESC[H  = clear screen + cursor home
clr:		DB	27,91,50,74,27,91,72,0
; ESC[?25l = cursor invisible
invis:		DB	27,91,63,50,53,108,0
; ESC[?25h = cursor visible
vis:		DB	27,91,63,50,53,104,0
; ESC[ll;ccH = cursor position (ll/cc are runtime-patched ASCII digit pairs)
csr:		DB	27,91,108,108,59,99,99,72,0
; ESC[4D = cursor back 4
bw4:		DB	27,91,52,68,0
; ESC[1B = cursor down 1
dwn:		DB	27,91,49,66,0

; -------------------------------------------------------
; ANSI color strings for each piece / element
; -------------------------------------------------------
; Piece colors (classic Tetris Guideline approximation)
; Format: ESC[<bg>;<fg>m  then the char  then ESC[0m reset
;
;   Z = red bg, white fg       ESC[41;37m
;   S = green bg, white fg     ESC[42;37m
;   L = yellow bg, black fg    ESC[43;30m  (orange approx)
;   J = blue bg, white fg      ESC[44;37m
;   T = magenta bg, white fg   ESC[45;37m
;   I = cyan bg, black fg      ESC[46;30m
;   O = yellow bg, black fg    ESC[43;30m  (same as L bg, different char)
;
;   Wall = bold bright green   ESC[1;32m
;   Clear = white bg flash     ESC[47;30m
;   Score = bold bright cyan   ESC[1;36m
;   Reset = ESC[0m

; ESC[41;37m = red bg, white fg  (Z-piece)
col_z:		DB	27,91,52,49,59,51,55,109,0
; ESC[42;37m = green bg, white fg  (S-piece)
col_s:		DB	27,91,52,50,59,51,55,109,0
; ESC[43;30m = yellow bg, black fg  (L-piece, closest to orange)
col_l:		DB	27,91,52,51,59,51,48,109,0
; ESC[44;37m = blue bg, white fg  (J-piece)
col_j:		DB	27,91,52,52,59,51,55,109,0
; ESC[45;37m = magenta bg, white fg  (T-piece)
col_t:		DB	27,91,52,53,59,51,55,109,0
; ESC[46;30m = cyan bg, black fg  (I-piece)
col_i:		DB	27,91,52,54,59,51,48,109,0
; ESC[47;30m = white bg, black fg  (O-piece)
col_o:		DB	27,91,52,55,59,51,48,109,0
; ESC[1;32m = bold bright green  (arena frame)
col_wall:	DB	27,91,49,59,51,50,109,0
; ESC[5;47;30m = blink+white bg, black fg  (cleared row flash)
col_clear:	DB	27,91,53,59,52,55,59,51,48,109,0
; ESC[1;36m = bold bright cyan  (score digits)
col_score:	DB	27,91,49,59,51,54,109,0
; ESC[0m = reset all attributes
colreset:	DB	27,91,48,109,0

; -------------------------------------------------------
; Hex to 2-digit ASCII decimal table (for csrpos)
; Row/col 0..23 -> "01".."24"
; -------------------------------------------------------
hx2dec:		DB	'01','02','03','04','05','06'
		DB	'07','08','09','10','11','12'
		DB	'13','14','15','16','17','18'
		DB	'19','20','21','22','23','24'

; -------------------------------------------------------
; Score table (BCD bytes, low then high)
; -------------------------------------------------------
scrtbl:		DB	02h,00h		; 1 line  =  200
		DB	05h,00h		; 2 lines =  500
		DB	09h,00h		; 3 lines =  900
		DB	14h,00h		; 4 lines = 1400

; -------------------------------------------------------
; Kick tables for I-piece wall-kick
; -------------------------------------------------------
kick1:		DB	0,255,254,0,1
kick2:		DB	0,255,0,1,2

; -------------------------------------------------------
; Shape pointer and position variables
; -------------------------------------------------------
shape:		DW	zshape		; pointer to current shape+orientation
shapno:		DB	0		; shape index (0-6)
shapx:		DB	0		; shape X (screen col)
shapy:		DB	0		; shape Y (screen row)
shapo:		DB	0		; orientation (0-3)
clsnx:		DB	0		; collision X within shape
clsny:		DB	0		; collision Y within shape
araptr:		DW	0		; arena pointer for shape top-left
nrclr:		DB	0		; number of rows cleared this turn
rowsrc:		DW	0		; droprows source pointer
rowdst:		DW	0		; droprows destination pointer

; -------------------------------------------------------
; Shape dispatch table
; -------------------------------------------------------
shaptbl:	DW	zshape, sshape, lshape, jshape
		DW	tshape, ishape, oshape

; -------------------------------------------------------
; Tetromino shape data
; 4x4 characters, 4 orientations = 16 bytes each = 64 bytes per piece
; Space = empty cell, non-space = filled cell
; -------------------------------------------------------

; Z-piece  (char '#', red)
zshape:
z1:		DB	'##  '
		DB	' ## '
		DB	'    '
		DB	'    '
z2:		DB	'  # '
		DB	' ## '
		DB	' #  '
		DB	'    '
z3:		DB	'    '
		DB	'##  '
		DB	' ## '
		DB	'    '
z4:		DB	' #  '
		DB	'##  '
		DB	'#   '
		DB	'    '

; S-piece  (char '*', green)
sshape:
s1:		DB	' ** '
		DB	'**  '
		DB	'    '
		DB	'    '
s2:		DB	' *  '
		DB	' ** '
		DB	'  * '
		DB	'    '
s3:		DB	'    '
		DB	' ** '
		DB	'**  '
		DB	'    '
s4:		DB	'*   '
		DB	'**  '
		DB	' *  '
		DB	'    '

; L-piece  (char '@', yellow/orange)
lshape:
l1:		DB	'  @ '
		DB	'@@@ '
		DB	'    '
		DB	'    '
l2:		DB	' @  '
		DB	' @  '
		DB	' @@ '
		DB	'    '
l3:		DB	'    '
		DB	'@@@ '
		DB	'@   '
		DB	'    '
l4:		DB	'@@  '
		DB	' @  '
		DB	' @  '
		DB	'    '

; J-piece  (char '+', blue)
jshape:
j1:		DB	'+   '
		DB	'+++ '
		DB	'    '
		DB	'    '
j2:		DB	' ++ '
		DB	' +  '
		DB	' +  '
		DB	'    '
j3:		DB	'    '
		DB	'+++ '
		DB	'  + '
		DB	'    '
j4:		DB	' +  '
		DB	' +  '
		DB	'++  '
		DB	'    '

; T-piece  (char 'X', magenta)
tshape:
t1:		DB	' X  '
		DB	'XXX '
		DB	'    '
		DB	'    '
t2:		DB	' X  '
		DB	' XX '
		DB	' X  '
		DB	'    '
t3:		DB	'    '
		DB	'XXX '
		DB	' X  '
		DB	'    '
t4:		DB	' X  '
		DB	'XX  '
		DB	' X  '
		DB	'    '

; I-piece  (char 'H', cyan)
ishape:
i1:		DB	'    '
		DB	'HHHH'
		DB	'    '
		DB	'    '
i2:		DB	'  H '
		DB	'  H '
		DB	'  H '
		DB	'  H '
i3:		DB	'    '
		DB	'    '
		DB	'HHHH'
		DB	'    '
i4:		DB	' H  '
		DB	' H  '
		DB	' H  '
		DB	' H  '

; O-piece  (char 'O', yellow)
oshape:
o1:		DB	' OO '
		DB	' OO '
		DB	'    '
		DB	'    '
o2:		DB	' OO '
		DB	' OO '
		DB	'    '
		DB	'    '
o3:		DB	' OO '
		DB	' OO '
		DB	'    '
		DB	'    '
o4:		DB	' OO '
		DB	' OO '
		DB	'    '
		DB	'    '

; -------------------------------------------------------
; Arena - 20 rows of 10 playfield cols + frame + null
; Row format: ' |' + 10 cells + '| ' + null = 15 bytes
; Bottom: ' [==========] ' + null
; Padding row: 15 spaces + null (shape can extend 1 below)
; -------------------------------------------------------
arena:
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' |          | ',0
		DB	' [==========] ',0
		DB	'              ',0	; shape extends 1 below

; -------------------------------------------------------
; Controls display
; -------------------------------------------------------
ctrlxy:		DB	02h,02h		; row 2, col 2 (arena interior, full width)
controls:
		; Title: bold cyan "**TETRIS**" (10 visible chars)
		DB	27,91,49,59,51,54,109,42,42,84,69,84,82,73,83,42,42,27,91,48,109,0
		DB	32,0			; blank line
		; Section header: bold yellow " CONTROLS:"
		DB	27,91,49,59,51,51,109,32,67,79,78,84,82,79,76,83,58,27,91,48,109,0
		; Key lines (10 visible chars): bold-white key/arrow, normal action
		; W/^-ROTATE
		DB	27,91,49,59,51,55,109,87,27,91,48,109,47,27,91,49,59,51,55,109,94,27,91,48,109,45,82,79,84,65,84,69,0
		; A/<-LEFT
		DB	27,91,49,59,51,55,109,65,27,91,48,109,47,27,91,49,59,51,55,109,60,27,91,48,109,45,76,69,70,84,32,32,0
		; D/>-RIGHT
		DB	27,91,49,59,51,55,109,68,27,91,48,109,47,27,91,49,59,51,55,109,62,27,91,48,109,45,82,73,71,72,84,32,0
		; S/v-DOWN
		DB	27,91,49,59,51,55,109,83,27,91,48,109,47,27,91,49,59,51,55,109,118,27,91,48,109,45,68,79,87,78,32,32,0
		; SPC-FAST  (line 1 of 2)
		DB	27,91,49,59,51,55,109,83,80,67,27,91,48,109,45,70,65,83,84,32,32,0
		;     DROP  (line 2 of 2)
		DB	32,32,32,32,68,82,79,80,32,32,0
		; ESC-PAUSE
		DB	27,91,49,59,51,55,109,69,83,67,27,91,48,109,45,80,65,85,83,69,32,0
		DB	32,0			; blank line
		; " TO PLAY: " in bold yellow
		DB	27,91,49,59,51,51,109,32,84,79,32,80,76,65,89,58,32,27,91,48,109,0
		; S - START in green
		DB	27,91,51,50,109,32,83,27,91,48,109,32,45,32,83,84,65,82,84,0
		; Q - QUIT in red
		DB	27,91,51,49,109,32,81,27,91,48,109,32,45,32,81,85,73,84,32,0
		DB	0			; end of controls list

; -------------------------------------------------------
; Stack
; -------------------------------------------------------
		DS	32			; 16-level stack space
stack:
stacko:		DW	0			; saved original stack pointer

		END
