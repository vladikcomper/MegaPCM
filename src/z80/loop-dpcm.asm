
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
	jp	po, DPCMLoop_NormalPhase.ReadAheadExhausted2_DI		; 10	if bc == 0, branch

	jp	DPCMLoop_NormalPhase

; --------------------------------------------------------------
; DPCM: Main playback loop (readahead & playback)
; --------------------------------------------------------------
; Registers:
;	bc	= Remaining length in ROM bank
;	de 	= Sample buffer pos (read-ahead)
;	hl	= ROM pos
; --------------------------------------------------------------

DPCMLoop_NormalPhase_KeepNibble_SyncBlock_EXX:
	push	af							; 11
	exx								; 4
	ei								; 4
	ld	a, (de)							; 7
	; WARNING! BUG? A register is corrupt, which can happen between nibbles 0 and 1
	pop	af							; 10
	di								; 4
	ret								; 10
	; Cycles: 50

; --------------------------------------------------------------

DPCMLoop_NormalPhase_KeepNibble0_EXX_DI:
	ld	iyh, a							; 8
	call	DPCMLoop_NormalPhase_KeepNibble_SyncBlock_EXX		; 17+50
	jr	DPCMLoop_NormalPhase.Nibble0_DI				; 12
	; Cycles: 87

; --------------------------------------------------------------
DPCMLoop_NormalPhase_KeepNibble1_EXX_DI:
	; FIXME: This, or `ld iyh, a` is probably not needed?
	ld	a, iyh							; 8
	call	DPCMLoop_NormalPhase_KeepNibble_SyncBlock_EXX		; 17+50
	jr	DPCMLoop_NormalPhase.Nibble1_DI				; 12
	; Cycles: 87

; --------------------------------------------------------------
DPCMLoop_NormalPhase_NoCycleStealing:
	ld	a, 0h							; +7*	used as entry point to the loop for poor emulators
									;	... that don't emulate cycle-stealing
DPCMLoop_NormalPhase:
	; Handle "read-ahead" buffer (part 1)
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	jp	po, .ReadAheadExhausted2_DI				; 10/17	if bc == 0, branch (FIXME: This should waste more cycles than the branch below)

.Nibble0_DI:
	; Play Nibble 0 from `SampleBuffer`, decode Nibble 1 next
	PlaybackDPCM_Run_Nibble0_DI DPCMLoop_NormalPhase_KeepNibble0_EXX_DI	; 85/52

	; Handle "read-ahead" buffer (part 2)
	ldi								; 16+3.3*
	ei								; 4	enable interrupts to catch interrupts (duh)
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e` (NOTE: interrupts are still disabled 1 instruction after `ei`)
	jp	po, .ReadAheadExhausted					; 10/17	if bc == 0, branch

	; Play Nibble 1 from `SampleBuffer`, decode Nibble 0 next
.Nibble1:
	di								; 4
.Nibble1_DI:
	PlaybackDPCM_Run_Nibble1_DI DPCMLoop_NormalPhase_KeepNibble1_EXX_DI	; 86/52

	ei								; 4
	PlaybackDPCM_ChkReadahead	e, d				; 8
	di								; 4
.sm1:	jp	nc, DPCMLoop_NormalPhase				; 10	NOTE: jump corrected to `DPCMLoop_NormalPhase_NoCycleStealing` if callibration is applied

	; Total "DPCMLoop_NormalPhase" cycles: ~271 + 7* (per 2 samples) = 139 (per sample)
	; *) additional cycles lost due to M68K bus access on average

; --------------------------------------------------------------
.ReadAheadFull:
	; Emulate "read-ahead" buffer read	
	di								; 4
	push	hl							; 11
	adc	hl, hl							; 15
	pop	hl							; 10

	; Play Nibble 0 from `SampleBuffer`, decode Nibble 1 next
	; FIXME: Should we really go back to `.Nibble0_DI`?
	PlaybackDPCM_Run_Nibble0_DI DPCMLoop_NormalPhase_KeepNibble0_EXX_DI	; 85/52

	; Waste 40 cycles
	inc	hl							; 6
	dec	hl							; 6
	inc	hl							; 6
	ei								; 4
	dec	hl							; 6
	jr	.Nibble1						; 12

; --------------------------------------------------------------
.ReadAheadExhausted_KeepNibble1_EXX_DI:
	ld	a, iyh							; 8
	call	DPCMLoop_NormalPhase_KeepNibble_SyncBlock_EXX		; 17+50
	jr	.ReadAheadExhausted_DI					; 12

; --------------------------------------------------------------
.ReadAheadExhausted:
	di

.ReadAheadExhausted_DI:
	PlaybackDPCM_Run_Nibble1_DI  .ReadAheadExhausted_KeepNibble1_EXX_DI

.ReadAheadExhausted2_DI:
	; NOTE: Enabling interrupts so we don't miss VBlank if it fires.
	; Initial VBlank trigger lasts ~171 cycles, so we shouldn't disable
	; interrupts for longer than that. Missing VBlank may mess up
	; "DMA protection" (avoiding ROM access during VBlank)
	ei

.ReadAheadExhausted2:
	; Are we done playing?
	ld	a, (CurrentBank)
	cp	(ix+sActiveSample.endBank)			; current bank is the last one?
	jr	nz, DPCMLoop_NormalPhase_LoadNextBank		; if not, branch
	; fallthrough

; --------------------------------------------------------------
; DPCM: Draining loop (playback only)
; --------------------------------------------------------------

DPCMLoop_DrainPhase:
	di							; 4
.Nibble0_DI:
	PlaybackDPCM_Run_Draining_Nibble0 .SubKeepNibble_EXX_DI

	; FIXME: Waste cycles
	ei
	nop
	nop

	di
.Nibble1_DI:
	PlaybackDPCM_Run_Draining_Nibble1 .SubKeepNibble_EXX_DI
	dec	a						; 4
	ei							; 4
	cp	e						; 4
	jr	nz, DPCMLoop_DrainPhase				; 7/12

; --------------------------------------------------------------
.Drained_EXX_DI:
	exx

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
.SubKeepNibble_EXX_DI:
	exx

.SubKeepNibble_DI:
	; FIXME: Skip cycles
	ei
	push	af
	pop	af
	di
	; FIXME: Must be a macro
	exx
	ld	a, (bc)
	ld	(YM_Port0_Data), a
	ld	a, iyh							; 8
	add	iyl							; 8
	ld	iyh, a							; 8
	exx
	jr	nc, .SubKeepNibble_DI
	exx
	ret


; --------------------------------------------------------------
; DPCM: Loads next bank
; --------------------------------------------------------------

DPCMLoop_NormalPhase_LoadNextBank:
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
	jp	DPCMLoop_NormalPhase

; --------------------------------------------------------------
; DPCM: Apply calibration for inaccurate emulators
; --------------------------------------------------------------
; NOTE: This is when finishing `CalibrationLoop`, only if
; calibration is required. Calibration cannot be reverted.
; --------------------------------------------------------------

DPCMLoop_ApplyCalibration:
	ld	hl, DPCMLoop_NormalPhase.sm1+1
	ld	(hl), DPCMLoop_NormalPhase_NoCycleStealing&0FFh
	inc	hl
	ld	(hl), DPCMLoop_NormalPhase_NoCycleStealing>>8
	ret

; --------------------------------------------------------------
; DPCM: VBlank loop (playback only)
; --------------------------------------------------------------

; --------------------------------------------------------------
DPCMLoop_VBlank:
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
	call	DPCMLoop_VBlankPhase.Nibble0
	call	DPCMLoop_VBlankPhase.LastIteration		; finalize VBlank now

	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	nz, .ExitVBlankPhase				; if not, branch

	PlaybackDPCM_Run_Draining_Nibble1 DPCMLoop_VBlankPhase.SubKeepNibble_EXX

.ExitVBlankPhase:
	pop	bc
	pop	af
	ei							; 4
	ret

; --------------------------------------------------------------
VBlankPhase_EnterAfterNibble0:
	; ### Register A contains pitch in-between nibble 0 and 1
	; ### Still doesn't work?
	; ### FIXME: Doesn't matter during Drain phase, but still true?
	pop	af
	ld	iyh, a
	push	af

	push	bc
	ld	b, 143

	; FIXME: Do not allow to fully drain the buffer!
	call	DPCMLoop_VBlankPhase.Nibble1
	call	DPCMLoop_VBlankPhase.LastIteration		; finalize VBlank now

	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	z, .ExitVBlankPhase				; if yes, branch

	PlaybackDPCM_Run_Draining_Nibble0  DPCMLoop_VBlankPhase.SubKeepNibble_EXX

.ExitVBlankPhase:
	pop	bc
	pop	af
	; WARNING! Must update register A because pitch was refreshed!
	ld	a, iyh
	ei							; 4
	ret

; --------------------------------------------------------------
DPCMLoop_VBlankPhase:

.Nibble0:
	djnz	.Nibble0_Ok					; 13
	ret

.Nibble0_Ok:
	PlaybackDPCM_Run_Draining_Nibble0  .SubKeepNibble_EXX	; 100/67

	; FIXME: Verify this
	; WARNING! Cannot touch register A inbetween Nibble 0/1 playback!
	push	af						; 11
	ld	a, 0FFh						; 7
	ld	(VBlankActive), a				; 13
	pop	af						; 10

.Nibble1:
	djnz	.Nibble1_Ok					; 13
	ret

.Nibble1_Ok:
	PlaybackDPCM_Run_Draining_Nibble1 .SubKeepNibble_EXX	; 86/52
	; FIXME: Do not allow to fully drain the buffer! (Double `dec`?)
	dec	a						; 4
	nop							; 4
	cp	e						; 4	are we drained?
	jr	nz, DPCMLoop_VBlankPhase			; 12/7	if not, branch
	ret

.LastIteration:
	exx
	; NOTE: We must save register `c` because it contains last sample
	ld	iyl, c						; 8	reloaded by `PlaybackDPCM_LoadPitch` anyways
	PlaybackDPCM_LoadVolume_EXX
	ld	c, iyl						; 8
	exx
	PlaybackDPCM_LoadPitch

	rst	ProcessCommandInput				; 11+22	returns a=0 once driver input is processed
	ld	(VBlankActive), a				; 13	report we're out of VBlank
	ret							; 10

; --------------------------------------------------------------
.SubKeepNibble_EXX:
	exx								; 4
	jr	.SubKeepNibble_2					; 12

; --------------------------------------------------------------
.SubKeepNibble:
	djnz	.SubKeepNibble_2					; 13/8
	inc	b							; 4	make upper `djnz` work ...
	exx
	ret

.SubKeepNibble_2:
	; FIXME: Skip cycles
	push	af
	pop	af

	; FIXME: Must be a macro
	exx
	ld	a, (bc)
	ld	(YM_Port0_Data), a
	ld	a, iyh							; 8
	add	iyl							; 8
	ld	iyh, a							; 8
	exx
	jr	nc, .SubKeepNibble
	exx
	ret
