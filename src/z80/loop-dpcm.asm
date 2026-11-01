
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

	; Init playback registers ...
	PlaybackDPCM_Init_DI	SampleBuffer, DPCMTables

	; Init read ahead registers ...
	ld	de, SampleBuffer

DPCMLoop_Reload_DI:
	ld	hl, (ActiveSample+sActiveSample.startOffset)	; 16
	ld	bc, (ActiveSample+sActiveSample.startLength)	; 20

	; Set initial ROM bank ...
	ld	a, (ActiveSample+sActiveSample.startBank)
	rst	SetBank

	; Initial buffer fill
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	jp	po, DPCMLoop_NormalPhase.ReadAheadExhausted2_DI		; 10	if bc == 0, branch

	jr	DPCMLoop_NormalPhase

; --------------------------------------------------------------
; DPCM: Main playback loop (readahead & playback)
; --------------------------------------------------------------
; Registers:
;	bc	= Remaining length in ROM bank
;	de 	= Sample buffer pos (read-ahead)
;	hl	= ROM pos
; --------------------------------------------------------------

DPCMLoop_NormalPhase_SkipBeforeNibble0:
	; FIXME: Emulate fill "read ahead" buffer
	; FIXME: Enable interrupts
	nop
	nop
	nop
	nop
	nop

	PlaybackDPCM_Run_PitchAndGetPos				; 36
	jr	c, DPCMLoop_NormalPhase.sw2			; 7/12
	jr	DPCMLoop_NormalPhase_SkipBeforeNibble0		; 12

; --------------------------------------------------------------
DPCMLoop_NormalPhase_SkipBeforeNibble1_EXHLA:
	; FIXME: Emulate fill "read ahead" buffer
	; FIXME: Enable interrupts
	nop
	nop
	nop
	nop
	nop

	PlaybackDPCM_Run_PitchOnly				; 32
	jr	c, DPCMLoop_NormalPhase.sw1_EXHLA		; 7/12
	jr	DPCMLoop_NormalPhase_SkipBeforeNibble1_EXHLA	; 12

; --------------------------------------------------------------
DPCMLoop_NormalPhase_SkipBeforeNibble1_NoFetch_EXHLA:
	; FIXME: Emulate fill "read ahead" buffer
	; FIXME: Enable interrupts
	nop
	nop
	nop
	nop
	nop

	PlaybackDPCM_Run_PitchOnly					; 32
	jr	c, DPCMLoop_NormalPhase.sw3_EXHLA			; 7/12
	jr	DPCMLoop_NormalPhase_SkipBeforeNibble1_NoFetch_EXHLA	; 12

; --------------------------------------------------------------
DPCMLoop_NormalPhase_NoCycleStealing:
	ld	a, 0h							; +7*	used as entry point to the loop for poor emulators
									;	... that don't emulate cycle-stealing
DPCMLoop_NormalPhase:
	; Decode and play Nibble 0 from `SampleBuffer`
	di								; 4
	PlaybackDPCM_Run_Nibble0_DI					; 78
	jr	nc, DPCMLoop_NormalPhase_SkipBeforeNibble1_EXHLA	; 7/12	if pitch step wasn't applied, branch

	; Fill "read ahead" buffer (2 bytes)
	; WARNING! Do not touch register A as it contains pitch value!
.sw1_EXHLA:
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	jp	po, .ReadAheadExhausted_EXHLA_DI			; 10	if bc == 0, branch (FIXME: This should waste more cycles than the branch below)
	ldi								; 16+3.3*
	ei								; 4	enable interrupts to catch interrupts (duh)
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e` (NOTE: interrupts are still disabled 1 instruction after `ei`)
	jp	po, .ReadAheadExhausted_EXHLA				; 10	if bc == 0, branch

	; Decode and play Nibble 1 from `SampleBuffer`
.Playback_Nibble1_EXHLA:
	di								; 4
	PlaybackDPCM_Run_Nibble1_DI					; 79
	jr	nc, DPCMLoop_NormalPhase_SkipBeforeNibble0		; 7/12	if pitch step wasn't applied, branch

.sw2:	ei								; 4
	PlaybackDPCM_ChkReadahead	e, d				; 8
.sm1:	jp	nc, DPCMLoop_NormalPhase				; 18	NOTE: jump corrected to `DPCMLoop_NormalPhase_NoCycleStealing` if callibration is applied

	; Total "DPCMLoop_NormalPhase" cycles: ~271 + 7* (per 2 samples)
	; *) additional cycles lost due to M68K bus access on average

; --------------------------------------------------------------
.ReadAheadFull:
	di								; 4
	PlaybackDPCM_Run_Nibble0_DI					; 76
	jr	nc, DPCMLoop_NormalPhase_SkipBeforeNibble1_NoFetch_EXHLA; 7/12

	; Sync block (post-playback)
.sw3_EXHLA:
	ei								; 4
	; TODO: Sync
	jr	.Playback_Nibble1_EXHLA					; 12

; --------------------------------------------------------------
.ReadAheadExhausted_EXHLA:
	di

.ReadAheadExhausted_EXHLA_DI:
	PlaybackDPCM_Run_Nibble1_DI
	; FIXME: What if pitch worked? But who cares

.ReadAheadExhausted2_DI:
	; NOTE: Enabling interrupts so we don't miss VBlank if it fires.
	; Initial VBlank trigger lasts ~171 cycles, so we shouldn't disable
	; interrupts for longer than that. Missing VBlank may mess up
	; "DMA protection" (avoiding ROM access during VBlank)
	ei							; 4

.ReadAheadExhausted2:
	; Are we done playing?
	ld	a, (CurrentBank)
	cp	(ix+sActiveSample.endBank)			; current bank is the last one?
	jr	nz, DPCMLoop_NormalPhase_LoadNextBank		; if not, branch

; --------------------------------------------------------------
; DPCM: Draining loop (playback only)
; --------------------------------------------------------------

DPCMLoop_DrainPhase:
	; Decode and play Nibble 0 from the sample buffer + drain check
	di								; 4
	PlaybackDPCM_Run_Draining_Nibble0	e, .Drained_EXX_DI	; 93/24
	call	nc, .SyncBeforeNextNibble_EXHLA				; 10/17

	; FIXME: Spread sending of samples properly
	; Waste 66 cycles
	push	af							; 11
	pop	af							; 10
	push	af							; 11
	pop	af							; 10
	ei								; 4
	inc	hl							; 6
	dec	hl							; 6
	nop								; 4
	nop								; 4

	; Decode and play Nibble 1 from the sample buffer
	di								; 4
	PlaybackDPCM_Run_Draining_Nibble1				; 75
	ei								; 4
	call	nc, .SyncBeforeNextNibble				; 10/17
	jr	DPCMLoop_DrainPhase					; 12

	; Total "DPCMLoop_DrainPhase" cycles: ~271 + 7* (per 2 samples)
	; *) additional cycles lost due to M68K bus access on average

; --------------------------------------------------------------
.SyncBeforeNextNibble_EXHLA:	; shouldn't touch HL' because it's swapped
.SyncBeforeNextNibble:
	; FIXME: Verify and correct cycles lost here
	push	af							; 11
	pop	af							; 10
	push	af							; 11
	pop	af							; 10
	push	af							; 11
	pop	af							; 10

	PlaybackDPCM_Run_PitchOnly					; 32
	jr	nc, .SyncBeforeNextNibble				; 7/12
	ret								; 10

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

DPCMLoop_VBlank:
	; FIXME: Finish this
	; FIXME: Check which sample we're playing
	ei						; 4
	ret						; 10
