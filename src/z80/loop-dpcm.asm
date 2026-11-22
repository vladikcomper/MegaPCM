
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; DPCM loop module
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

; ------------------------------------------------------------------------------
; Loop initialization
; ------------------------------------------------------------------------------
; INPUT:
;	ix	Pointer to `sSample` structure
; ------------------------------------------------------------------------------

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

; ------------------------------------------------------------------------------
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
	rst	SetBank__#CanRunEI
	di

	; Load DPCM delta table based on last byte from the header (read back to header)
	ld	hl, (ActiveSample+sActiveSample.startOffset)
	dec	l				; move back to read last byte of the header (we're sure this won't cross the bank boundary or even 256-byte boundary)
	ld	a, (hl)				; a = Delta table index * 10h
	call	LoadDPCMTable_DI		; NOTE: This trashes *all* registers, so we have to do it after `LoadActiveSampleData_DI`
	; fallthrough

; ------------------------------------------------------------------------------
DPCMLoop_Cont:
	ld	ix, ActiveSample

DPCMLoop_Reload_DI:
	; Init playback registers ...
	DPCM_Init_DI	SampleBuffer, DPCMTables

	; Init read ahead registers ...
	ld	de, SampleBuffer

	ld	hl, (ActiveSample+sActiveSample.startOffset)	; 16
	ld	bc, (ActiveSample+sActiveSample.startLength)	; 20

	; Set initial ROM bank ...
	ld	a, (ActiveSample+sActiveSample.startBank)
	rst	SetBank__#CanRunEI
	di

	; Initial buffer fill
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	DPCM_InitDecoder_DI						; 50
	jp	po, DPCMLoop_ReadAheadExhausted2_DI			; 10	if bc == 0, branch

	jr	DPCMLoop_NormalPhase.MainLoop_DI			; 12

; ------------------------------------------------------------------------------
; DPCM: Main playback loop (readahead & playback)
; ------------------------------------------------------------------------------
; Registers:
;	bc	= Remaining length in ROM bank
;	de 	= Sample buffer pos (read-ahead)
;	hl	= ROM pos
; ------------------------------------------------------------------------------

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

	; Waste 52 cycles
	ei								; 4
	push	hl							; 10
	add	hl, hl							; 11
	pop	hl							; 11
	di								; 4
	jr	.Nibble0_DI						; 12

; ------------------------------------------------------------------------------
.keptNibble1_EXX_DI:
	; WARNING! Should've wasted more cycles?
	ld	a, l							; 4
	exx								; 4
	DPCM_ChkReadahead e, d						; 8
	ld	a, iyh							; 8
	nop								; 4
	nop								; 4
	jp	nc, .FetchAndNibble1_DI					; 10
	jr	.ReadAheadFull_OnNibble1_DI				; 12

; ------------------------------------------------------------------------------
.keptNibble0_EXX_DI:
	ld	iyh, a							; 8
	ld	a, e							; 4
	exx								; 4
	DPCM_ChkReadahead e, d						; 8
	jp	c, .ReadAheadFull_OnNibble0_DI				; 10

.MainLoop_DI_NoCycleStealing:	; NOTE: Should've wasted 1 less cycle
	nop								; 4
	nop								; 4
	; fallthrough

; ------------------------------------------------------------------------------
.MainLoop_DI:
	; Handle "read-ahead" buffer (part 1)
	ei								; 4	enable interrupts
	ldi								; 16+3.3*
	ld	d, SampleBuffer>>8					; 7	fix `d` in case of carry from `e`
	di								; 4
	jp	po, DPCMLoop_ReadAheadExhausted2_DI			; 10	if bc == 0, branch (FIXME: This should waste more cycles than the branch below)

	; Play Nibble 0 from `SampleBuffer`, decode Nibble 1 next
.Nibble0_DI:
	DPCM_Run_Nibble0_DI .keptNibble0_EXX_DI				; 85/52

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
	DPCM_Run_Nibble1_DI .keptNibble1_EXX_DI				; 86/52
	DPCM_ChkReadahead e, d						; 8
.sm1:	jp	nc, .MainLoop_DI					; 10

	; Total "DPCMLoop_NormalPhase" cycles: ~271 + 7* (per 2 samples) = 139 (per sample)
	; *) additional cycles lost due to M68K bus access on average
 
; ------------------------------------------------------------------------------
.ReadAheadFull_OnNibble0_DI:
	; Waste 36 cycles
	push	hl							; 10
	ei								; 4
	ld	h, 0							; 7
	pop	hl							; 11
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

; ------------------------------------------------------------------------------
; DPCM: Read ahead exhausted handler
; ------------------------------------------------------------------------------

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

	ld	h, 0						; destroy ROM pointer, that's how we know we're in Drain phase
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
	; WARNING! If we've just returned from VBlank drained, this skips one extra frame!
	call	WaitVBlankEnd					; we must wait until start of next frame
	jp	DPCMLoop_Reload_DI				; re-enter playback loop

; ------------------------------------------------------------------------------
; DPCM: Draining loop (playback only)
; ------------------------------------------------------------------------------

DPCMLoop_DrainLoop:
	TraceMsg "Enter DrainLoop"
	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	ld	a, iyh						; setup pitch
	jr	z, .Nibble1					; if yes, branch
	jr	.Nibble0					; ###

; ------------------------------------------------------------------------------
.Nibble0_Preamble:
	djnz	.Nibble0					; 13
	xor	a						; 4	Carry = 0
	ret							; 10

.Nibble0:
	DPCM_Run_Draining2_Nibble0 e, .Drained_EXX, .keptNibble0_EXX	; 97/71/28

	; Waste 32 cycles
	; WARNING! Cannot touch register A here!
	inc	hl						; 6
	dec	hl						; 6
	ei							; 4
	inc	hl						; 6
	dec	hl						; 6
	di							; 4

.Nibble1_Preamble:
	djnz	.Nibble1					; 13
	ld	iyh, a						; 8	save pitch
	xor	a						; 4	Carry = 0
	ret							; 10

.Nibble1:
	DPCM_Run_Draining_Nibble1 .keptNibble1_EXX		; 93/52

	; Waste 29 cycles
	; FIXME: Assert Carry=1
	ret	nc						; 5	NOTE: Carry=1
	ei							; 4
	nop							; 4
	di							; 4
	jr	.Nibble0_Preamble				; 12

; ------------------------------------------------------------------------------
.Drained_EXX:
	exx							; 4
	scf							; 4	Carry = 1
	ret							; 10

; ------------------------------------------------------------------------------
.keptNibble0_EXX:
	; Waste ?? cycles
	ld	iyh, a						; 8	update pitch value
	exx							; 4
	ret	c						; 5	NOTE: Carry=0
	ret	c						; 5	NOTE: Carry=0
	ei							; 4
	ret	c						; 5	NOTE: Carry=0
	nop							; 4
	nop							; 4
	di							; 4
	jr	.Nibble0_Preamble				; 12

; ------------------------------------------------------------------------------
.keptNibble1_EXX:
	; Waste 74 cycles
	ld	a, iyh						; 8	reload pitch
	exx							; 4
	waste21Cycles						; 21
	ei							; 4
	waste21Cycles						; 21
	di							; 4
	jr	.Nibble1_Preamble				; 12

; ------------------------------------------------------------------------------
; DPCM: Loads next bank
; ------------------------------------------------------------------------------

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
	rst	SetBank2__#RunsEI

	; Jump back to playback loop where we left off...
	; TODO: Make sure lack of "readahead buffer full" check won't cause issues
	di
	jp	DPCMLoop_NormalPhase.MainLoop_DI

; ------------------------------------------------------------------------------
; Routines to keep playing Nibble 0 / Nible 1 until pitch step works
; ------------------------------------------------------------------------------

DPCMLoop_RunNibble0UntilPitched_KeepNibble_EXX:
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

; ------------------------------------------------------------------------------
DPCMLoop_RunNibble0UntilPitched:
	; WARNING! Never enter when drained!
	DPCM_Run_Draining_Nibble0 DPCMLoop_RunNibble0UntilPitched_KeepNibble_EXX ; 78/52
	ret							; 10
	; Cycles: 88

; ------------------------------------------------------------------------------
DPCMLoop_RunNibble1UntilPitched_KeepNibble_EXX:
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

; ------------------------------------------------------------------------------
DPCMLoop_RunNibble1UntilPitched:
	; WARNING! Cannot touch register A here!
	DPCM_Run_Draining_Nibble1 DPCMLoop_RunNibble1UntilPitched_KeepNibble_EXX ; 93/52
	ret							; 10
	; Cycles: 103

; ------------------------------------------------------------------------------
; DPCM: Apply calibration for inaccurate emulators
; ------------------------------------------------------------------------------
; NOTE: This is when finishing `CalibrationLoop`, only if
; calibration is required. Calibration cannot be reverted.
; ------------------------------------------------------------------------------

DPCMLoop_ApplyCalibration:
	ld	hl, DPCMLoop_NormalPhase.sm1+1
	ld	(hl), DPCMLoop_NormalPhase.MainLoop_DI_NoCycleStealing&0FFh
	inc	hl
	ld	(hl), DPCMLoop_NormalPhase.MainLoop_DI_NoCycleStealing>>8
	ret

; ------------------------------------------------------------------------------
; DPCM: VBlank loop (playback only)
; ------------------------------------------------------------------------------

DPCMLoop_VBlank:
	push	af

	; Check whether interrupt occured in-between playing Nibble 0 and 1
	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	z, DPCMLoop_VBlankPhase_EnterAfterNibble0	; if yes, branch
	; fallthrough

; ------------------------------------------------------------------------------
DPCMLoop_VBlankPhase_EnterNormal:
	push	bc

	; Run drain phase ...
	ld	b, 143						; b = number of samples to output
	call	DPCMLoop_DrainLoop.Nibble0
	jr	c, .Drained					; if drained, branch

	call	DPCMLoop_VBlankPhase_LastIteration

	; We must stop phase at the same nibble as when entering VBlank phase
	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	nz, .ExitVBlankPhase

	; NOTE: Must've read from ROM here, but luckily we can survive even pitch 1, which skips 256 samples
	ld	a, iyh						; load pitch
	call	DPCMLoop_RunNibble1UntilPitched

.ExitVBlankPhase:
	pop	bc

.ExitVBlankPhase2:
	pop	af
	ei
	ret

; ------------------------------------------------------------------------------
.Drained:
	; FIXME: Waste cycles so last iteration happens at consistent timing
	; FIXME: Assert that we must not drain during Normal phase as it's buggy
	call	DPCMLoop_VBlankPhase_LastIteration
	pop	bc
	ld	b, 1						; force drain phase to halt immediately after leaving VBlank
	jr	.ExitVBlankPhase2

; ------------------------------------------------------------------------------
DPCMLoop_VBlankPhase_EnterAfterNibble0:
	; Register A contains pitch in-between nibble 0 and 1
	pop	af
	ld	iyh, a
	push	af

	push	bc
	ld	b, 143

	call	DPCMLoop_DrainLoop.Nibble1
	jr	c, .Drained

	call	DPCMLoop_VBlankPhase_LastIteration

	; We must stop phase at the same nibble as when entering VBlank phase
	exx
	ld	a, h						; HL points inside sample buffer after Nibble 0
	cp	SampleBuffer>>8					; are we in-between Nibble 0 and 1?
	exx
	jr	z, .ExitVBlankPhase				; if yes, branch

	; NOTE: Must've read from ROM here, but luckily we can survive even pitch 1, which skips 256 samples
	call	DPCMLoop_RunNibble0UntilPitched
	ld	iyh, a						; store pitch

.ExitVBlankPhase:
	pop	bc

.ExitVBlankPhase2:
	pop	af
	; WARNING! Must update register A because pitch was refreshed!
	ld	a, iyh
	ei
	ret

.Drained:
	; FIXME: Waste cycles so last iteration happens at consistent timing
	; FIXME: Assert that we must not drain during Normal phase as it's buggy
	call	DPCMLoop_VBlankPhase_LastIteration
	pop	bc
	ld	b, 1						; force drain phase to halt immediately after leaving VBlank
	jr	.ExitVBlankPhase2

; ------------------------------------------------------------------------------
DPCMLoop_VBlankPhase_LastIteration:
	exx
	; NOTE: We must save register `c` because it contains last sample
	ld	iyl, c						; 8	reloaded by `DPCM_LoadPitch` anyways
	DPCM_LoadVolume_EXX
	ld	c, iyl						; 8
	exx

	; NOTE: If pitch is 0, we won't proceed until it's updated, so we're skipping a frame.
	; Due to implementation details, zero pitch breaks VBlank phase.
	; WARNING! BUG! Pause/unpause during `WaitVBlankEnd` breaks everything
.pitch_loop:
	DPCM_LoadPitch						; 21	a, iyh = pitch
	or	a						; 4	is pitch 0?
	jr	nz, .pitch_ok					; 12/7	if yes, branch
	push	hl
	call	WaitVBlankEnd
	pop	hl
	jr	.pitch_loop

.pitch_ok:
	jp	ProcessCommandInput
