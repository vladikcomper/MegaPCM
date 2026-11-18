
; ==============================================================
; --------------------------------------------------------------
; Mega PCM 2.2
; --------------------------------------------------------------
; DPCM loop module
;
; (c) 2023-2026, Vladikcomper
; --------------------------------------------------------------

; --------------------------------------------------------------
; Loop initialization
; --------------------------------------------------------------
; INPUT:
;	ix	Pointer to `sSample` structure
; --------------------------------------------------------------

DPCMLoop:	; Classic DPCM
	di

	TraceMsg "Entering DPCMLoop"

	ld	a, LOOP_DPCM
	ld	(LoopId), a

	; Setup VInt ...
	ld	hl, DPCMLoop_VBlank
	ld	(VBlankRoutine), hl

	call	LoadActiveSampleData_DI		; `ActiveSample` is initialized with data from `ix`

	; Load DPCM delta table #0
	ld	hl, DPCM_DeltaTable_0
	call	LoadDPCMTable2_DI		; NOTE: This trashes *all* registers, so we have to do it after `LoadActiveSampleData_DI`

	jp	DPCMLoop_Cont

; --------------------------------------------------------------
DPCMHQLoop:	; DPCM-HQ
	di

	TraceMsg "Entering DPCMHQLoop"

	ld	a, LOOP_DPCM_HQ
	ld	(LoopId), a

	; Setup VInt ...
	ld	hl, DPCMLoop_VBlank
	ld	(VBlankRoutine), hl

	call	LoadActiveSampleData_DI		; `ActiveSample` is initialized with data from `ix`

	; Set initial ROM bank (required for reading the header)
	ld	a, (ActiveSample+sActiveSample.startBank)
	rst	SetBank

	; Load DPCM delta table based on last byte from the header (read back to header)
	ld	hl, (ActiveSample+sActiveSample.startOffset)
	dec	l				; move back to read last byte of the header (we're sure this won't cross the bank boundary or even 256-byte boundary)
	ld	a, (hl)				; a = Delta table index * 10h
	call	LoadDPCMTable_DI		; NOTE: This trashes *all* registers, so we have to do it after `LoadActiveSampleData_DI`
	; fallthrough

; --------------------------------------------------------------
DPCMLoop_Cont:
	ld	ix, ActiveSample

DPCMLoop_Reload_DI:
	; Init playback registers ...
	PlaybackDPCM_Init_DI	SampleBuffer, DPCMTables

	; Init read ahead registers ...
	ld	de, SampleBuffer

	ld	hl, (ActiveSample+sActiveSample.startOffset)	; 16
	ld	bc, (ActiveSample+sActiveSample.startLength)	; 20

	; Set initial ROM bank ...
	ld	a, (ActiveSample+sActiveSample.startBank)
	rst	SetBank

	; Initial buffer fill
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	PlaybackDPCM_InitDecoder_DI					; ???
	jp	po, DPCMLoop_ReadAheadExhausted2_DI			; 10	if bc == 0, branch

	jr	DPCMLoop_NormalPhase.MainLoop_DI			; 12

; --------------------------------------------------------------
; DPCM: Main playback loop (readahead & playback)
; --------------------------------------------------------------
; Registers:
;	bc	= Remaining length in ROM bank
;	de 	= Sample buffer pos (read-ahead)
;	hl	= ROM pos
; --------------------------------------------------------------

DPCMLoop_NormalPhase:

.ReadAheadFull_OnNibble1_DI:
	; FIXME: Readjust cycle wasters

	; Waste 26 cycles
	ret	nc							; 5	NOTE: Carry=1
	ret	nc							; 5
	ei								; 4
	nop								; 4
	nop								; 4
	di								; 4

	call	DPCMLoop_RunNibble1UntilPitched				; 17+95

	; Waste 34 cycles
	; FIXME: Assert Carry=1
	nop								; 4
	ei								; 4
	ret	nc							; 5	NOTE: Carry=1
	ret	nc							; 5	NOTE: Carry=1
	di								; 4
	jr	.Nibble0_DI						; 12

; --------------------------------------------------------------
.keptNibble1_EXX_DI:
	; WARNING! Should've wasted more cycles?
	ld	a, l							; 4
	exx								; 4
	PlaybackDPCM_ChkReadahead	e, d				; 8
	ld	a, iyh							; 8
	nop								; 4
	nop								; 4
	jp	nc, .FetchAndNibble1_DI					; 10
	jr	.ReadAheadFull_OnNibble1_DI				; 12

; --------------------------------------------------------------
.keptNibble0_EXX_DI:
	ld	iyh, a							; 8
	ld	a, e							; 4
	exx								; 4
	PlaybackDPCM_ChkReadahead	e, d				; 8
	jp	c, .ReadAheadFull_OnNibble0_DI				; 10
	nop								; 4
	nop								; 4
	; fallthrough

; --------------------------------------------------------------
; FIXME: Cycle stealing
.MainLoop_DI:
	; Handle "read-ahead" buffer (part 1)
	ei								; 4	enable interrupts
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	di								; 4
	jp	po, DPCMLoop_ReadAheadExhausted2_DI			; 10	if bc == 0, branch (FIXME: This should waste more cycles than the branch below)

	; Play Nibble 0 from `SampleBuffer`, decode Nibble 1 next
.Nibble0_DI:
	PlaybackDPCM_Run_Nibble0_DI .keptNibble0_EXX_DI			; 85/52

	; Handle "read-ahead" buffer (part 2)
	; WARNING! Cannot touch register A here!
.FetchAndNibble1_DI:
	ei								; 4	enable interrupts to catch interrupts (duh)
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e` (thi)
	di								; 4
	jp	po, DPCMLoop_ReadAheadExhausted_DI			; 10	if bc == 0, branch

	; Play Nibble 1 from `SampleBuffer`, decode Nibble 0 next
.Nibble1_DI:
	PlaybackDPCM_Run_Nibble1_DI .keptNibble1_EXX_DI			; 86/52
	PlaybackDPCM_ChkReadahead	e, d				; 8
	jp	nc, .MainLoop_DI					; 10

	; Total "DPCMLoop_NormalPhase" cycles: ~271 + 7* (per 2 samples) = 139 (per sample)
	; *) additional cycles lost due to M68K bus access on average
 
; --------------------------------------------------------------
.ReadAheadFull_OnNibble0_DI:
	; Waste 26 cycles
	ret	nc							; 5	NOTE: Carry=1
	ret	nc							; 5
	ei								; 4
	nop								; 4
	nop								; 4
	di								; 4

	call	DPCMLoop_RunNibble0UntilPitched				; 17+95

	; Waste 34 cycles
	; FIXME: Assert Carry=1
	nop								; 4
	ei								; 4
	ret	nc							; 5	NOTE: Carry=1
	ret	nc							; 5	NOTE: Carry=1
	di								; 4
	jr	.Nibble1_DI						; 12

; --------------------------------------------------------------
; DPCM: Read ahead exhausted handler
; --------------------------------------------------------------

DPCMLoop_ReadAheadExhausted_DI:
	; WARNING! Cannot touch register A here!
	call	DPCMLoop_RunNibble1UntilPitched				; 17+110

DPCMLoop_ReadAheadExhausted2_DI:
	; NOTE: Enabling interrupts so we don't miss VBlank if it fires.
	; Initial VBlank trigger lasts ~171 cycles, so we shouldn't disable
	; interrupts for longer than that. Missing VBlank may mess up
	; "DMA protection" (avoiding ROM access during VBlank)
	ei

	; Are we done playing?
	ld	a, (CurrentBank)
	cp	(ix+sActiveSample.endBank)			; current bank is the last one?
	jr	nz, DPCMLoop_LoadNextBank			; if not, branch

	di

.drainLoop:
	ld	b, 0						; samples = 256 (nibbles)
	call	DPCMLoop_DrainLoop				; enter drain phase until drained
	jr	nc, .drainLoop

	; NOTE: Enabling interrupts so we don't miss VBlank if it fires.
	; Initial VBlank trigger lasts ~171 cycles, so we shouldn't disable
	; interrupts for longer than that. Missing VBlank may mess up
	; "DMA protection" (avoiding ROM access during VBlank)
	ei

	; Are we looping?
	bit	FLAGS_LOOP, (ix+sActiveSample.flags)		; is sample set to loop?
	ret	z						; if not, return
	; NOTE: `WaitVBlankEnd` auto-disables interrupts after execution
	call	WaitVBlankEnd					; we must wait until start of next frame
	jp	DPCMLoop_Reload_DI				; re-enter playback loop

; --------------------------------------------------------------
; DPCM: Draining loop (playback only)
; --------------------------------------------------------------

DPCMLoop_DrainLoop:
	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	z, .Nibble1					; if yes, branch

; --------------------------------------------------------------
.Nibble0:
	djnz	.Nibble0_Ok					; 13
	xor	a						; 4	Carry = 0
	ret							; 10

.Nibble0_Ok:
	PlaybackDPCM_Run_Draining_Nibble0 .keptNibble0_EXX	; 78/52

	; Waste 32 cycles
	; WARNING! Cannot touch register A here!
	inc	hl						; 6
	dec	hl						; 6
	ei							; 4
	inc	hl						; 6
	dec	hl						; 6
	di							; 4

.Nibble1:
	djnz	.Nibble1_Ok					; 13
	ld	iyh, a						; 8
	xor	a						; 4	Carry = 0
	ret							; 10

.Nibble1_Ok:

	PlaybackDPCM_Run_Draining_Nibble1 .keptNibble1_EXX	; 93/52

	; Waste 22 cycles
	; FIXME: Assert Carry=1
	ret	nc						; 5	NOTE: Carry=1
	ret	nc						; 5	NOTE: Carry=1
	inc	hl						; 6
	dec	hl						; 6

	; Check if buffer is fully drained
	ei							; 4
	dec	a						; 4
	cp	e						; 4
	di							; 4
	jp	nz, .Nibble0					; 7/12

.Drained_DI:
	scf							; 4	Carry = 1
	ret

; --------------------------------------------------------------
.keptNibble0_EXX:
	; Waste 74 cycles
	ld	iyh, a						; 8	update pitch value
	exx							; 4
	waste21Cycles						; 21
	ei							; 4
	waste21Cycles						; 21
	di							; 4
	jr	.Nibble0					; 12

; --------------------------------------------------------------
.keptNibble1_EXX:
	; Waste 74 cycles
	ld	a, iyh						; 8	reload pitch
	exx							; 4
	waste21Cycles						; 21
	ei							; 4
	waste21Cycles						; 21
	di							; 4
	jr	.Nibble1					; 12

; --------------------------------------------------------------
; DPCM: Loads next bank
; --------------------------------------------------------------

DPCMLoop_LoadNextBank:
	; Prepare next bank id
	inc	a

	; Setup sample source and length
	ld	hl, ROMWindow			; hl = 8000h (alt: ld h, ROMWindow<<8)
	ld	b, h				; bc = 8000h (alt: ld b, 80h)
	cp	(ix+sActiveSample.endBank)	; current bank is the last one?
	jr	nz, .length_ok			; if not, branch
	ld	bc, (ActiveSample+sActiveSample.endLength)
.length_ok:

	; Switch to the next ROM bank
	rst	SetBank2

	; Jump back to playback loop where we left off...
	; TODO: Make sure lack of "readahead buffer full" check won't cause issues
	di
	jp	DPCMLoop_NormalPhase.MainLoop_DI

; --------------------------------------------------------------
;
; --------------------------------------------------------------

N: ; FIXME: Global name
.keepNibble_EXX:
	; Waste 87 cycles
	ld	iyh, a						; 8
	exx							; 4
	waste21Cycles						; 21
	waste21Cycles						; 21
	ei							; 4
	waste21Cycles						; 21	
	di							; 4
	nop							; 4
	; fallthrough

DPCMLoop_RunNibble0UntilPitched:
	PlaybackDPCM_Run_Draining_Nibble0 N.keepNibble_EXX	; 78/52
	ret							; 10
	; Cycles: 88

; --------------------------------------------------------------
NN: ; FIXME: Global name
.keepNibble_EXX:
	; Waste 87 cycles
	ld	a, iyh						; 8
	exx							; 4
	waste21Cycles						; 21
	waste21Cycles						; 21
	ei							; 4
	waste21Cycles						; 21
	di							; 4
	nop							; 4
	; fallthrough

DPCMLoop_RunNibble1UntilPitched:
	; WARNING! Cannot touch register A here!
	PlaybackDPCM_Run_Draining_Nibble1 NN.keepNibble_EXX	; 93/52
	ret							; 10
	; Cycles: 103


; --------------------------------------------------------------
; DPCM: Apply calibration for inaccurate emulators
; --------------------------------------------------------------
; NOTE: This is when finishing `CalibrationLoop`, only if
; calibration is required. Calibration cannot be reverted.
; --------------------------------------------------------------

DPCMLoop_ApplyCalibration:
	TraceException "Not implemented"
	ret

; --------------------------------------------------------------
; DPCM: VBlank loop (playback only)
; --------------------------------------------------------------

DPCMLoop_VBlank:
 ret ; ###
	push	af

	; Check whether interrupt occured in-between playing Nibble 0 and 1
	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	z, VBlankPhase_EnterAfterNibble0		; if yes, branch
	; fallthrough

VBlankPhase_EnterNormal:
	push	bc
	ld	b, 143

	; FIXME: Do not allow to fully drain the buffer!
	call	DPCMLoop_DrainLoop.Nibble0
	; FIXME: If Carry=1, then B>0, skip this many samples before last iteration!
	call	DPCMLoop_VBlankPhase_LastIteration

	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	nz, .ExitVBlankPhase				; if not, branch

	; NOTE: Must've read from ROM here, but luckily we can survive even pitch 1, which skips 256 samples
	ld	a, iyh
	call	DPCMLoop_RunNibble1UntilPitched

.ExitVBlankPhase:
	pop	bc
	pop	af
	ei							; 4
	ret

; --------------------------------------------------------------
VBlankPhase_EnterAfterNibble0:
	; Register A contains pitch in-between nibble 0 and 1
	; FIXME: Doesn't matter during drain phase but stull true?
	pop	af
	ld	iyh, a
	push	af

	push	bc
	ld	b, 143

	; FIXME: Do not allow to fully drain the buffer!
	call	DPCMLoop_DrainLoop.Nibble1
	; FIXME: If Carry=1, then B>0, skip this many samples before last iteration!
	call	DPCMLoop_VBlankPhase_LastIteration

	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	z, .ExitVBlankPhase				; if yes, branch

	; NOTE: Must've read from ROM here, but luckily we can survive even pitch 1, which skips 256 samples
	call	DPCMLoop_RunNibble0UntilPitched

.ExitVBlankPhase:
	pop	bc
	pop	af
	; WARNING! Must update register A because pitch was refreshed!
	ld	a, iyh
	ei							; 4
	ret

; --------------------------------------------------------------
DPCMLoop_VBlankPhase_LastIteration:
	exx
	; NOTE: We must save register `c` because it contains last sample
	ld	iyl, c						; 8	reloaded by `PlaybackDPCM_LoadPitch` anyways
	PlaybackDPCM_LoadVolume_EXX
	ld	c, iyl						; 8
	exx
	; FIXME: Pitch 0 makes VBlank permanent and breaks everything
	PlaybackDPCM_LoadPitch

	jp	ProcessCommandInput
