
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; Inline functions for DPCM playback
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

; ------------------------------------------------------------------------------
; Apply calibration for inaccurate emulators
; ------------------------------------------------------------------------------
; NOTE: This is called when finishing `CalibrationLoop`, only if calibration
; is required. Calibration cannot be reverted.
; ------------------------------------------------------------------------------

	macro	DPCMLoop_ApplyCalibration
	ld	hl, DPCMLoop_NormalPhase.sm1+1
	ld	(hl), DPCMLoop_NormalPhase.MainLoop_DI_NoCycleStealing&0FFh
	inc	hl
	ld	(hl), DPCMLoop_NormalPhase.MainLoop_DI_NoCycleStealing>>8
	endm

; ------------------------------------------------------------------------------
; Initializes playback registers
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	readaheadPtr - Initial readahead buffer pointer
;	dpcmDecodeTablesPtr - DPCM decode tables pointer
; 
; OUTPUT:
;	iyh	= Pitch counter
;	iyl	= Pitch
;	af'	= Initial sample
;	bc'	= Volume table ptr
;	de'	= DPCM decode tables pointer
;	hl'	= Playback position (in SampleBuffer)
; ------------------------------------------------------------------------------

	macro	DPCM_Init_DI readaheadPtr, dpcmDecodeTablesPtr
	exx					; 4
	ld	iyh, 00h			; 8	iyh = pitch counter
	DPCM_LoadVolume_EXX			; 45	bc = volume table
	DPCM_LoadPitch				; 21	iyl = pitch
	ld	de, dpcmDecodeTablesPtr		; 10	de' = dpcmDecodeTablesPtr
	ld	hl, readaheadPtr		; 10	hl' = readaheadPtr
	exx					; 4
	; Cycles: 102
	endm

; ------------------------------------------------------------------------------
; Decodes Nibble 0 for the playback loop
; ------------------------------------------------------------------------------

	macro	DPCM_InitDecoder_DI
	exx					; 4
	ex	af, af'				; 4
	ld	a, 80h				; 7	a' = initial sample
	ld	e, (hl)				; 4	read DPCM byte
	inc	l				; 4	next buffer byte
	ex	de, hl				; 4
	add	a, (hl)				; 7	a' = current sample
	inc	h				; 4	use nibble 1 decode table next
	ld	c, a				; 4	update sample
	ex	af, af'				; 4
	exx					; 4
	; Cycles: 50
	endm

; ------------------------------------------------------------------------------
; Loads playback pitch
; ------------------------------------------------------------------------------
; OUTPUT:
;	iyl	= Pitch value
;
; USES:
;	a
; ------------------------------------------------------------------------------

	macro	DPCM_LoadPitch
	ld	a, (ActiveSample+sActiveSample.pitch)	; 13
	ld	iyl, a					; 8
	; Cycles: 21
	endm

; ------------------------------------------------------------------------------
; Loads playback volume
; ------------------------------------------------------------------------------
; OUTPUT:
;	bc	= Volume table
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	DPCM_LoadVolume_EXX
	ld	bc, (ActiveSample+sActiveSample.volumeInputPtr)	; 20
	ld	a, (bc)						; 7
	and	0Fh						; 7
	add	VolumeTables>>8					; 7
	ld	b, a						; 4	bc = volume table
	; Cycles: 45
	endm

; ------------------------------------------------------------------------------
; DPCM Nibble Decoders for playback loop
; ------------------------------------------------------------------------------

	macro	DPCM_DecodeNibble0_EXHLA_EXX
	ex	af, af'				; 4	a = previous sample
	ld	e, (hl)				; 7	next DPCM byte
	inc	l				; 4	next buffer byte
	ex	de, hl				; 4
	add	a, (hl)				; 7	a' = current sample
	inc	h				; 4	use nibble 1 decode table next
	ld	c, a				; 4	update sample
	ex	af, af'				; 4
	; Cycles: 38
	endm

; ------------------------------------------------------------------------------

	macro	DPCM_DecodeNibble1_EXX
	ex	af, af'				; 4	a = previous sample
	add	a, (hl)				; 7	a' = current sample
	ld	c, a				; 4	update sample
	dec	h				; 4	use nibble 0 decode table next
	ex	de, hl				; 4
	ex	af, af'				; 4
	; Cycles: 27
	endm

; ------------------------------------------------------------------------------
; Executes playback tick/iteration in "normal" mode (playback + readahead)
; ------------------------------------------------------------------------------
; WARNING! This doesn't check if playback and readhead pointers clash!
; Make sure to buffer at least 2 samples ahead of time before calling this!
;
; WARNING! You cannot touch `a` register in-between _Nibble0/_Nibble1 calls!
; ------------------------------------------------------------------------------

	macro	DPCM_Run_Nibble0_DI locNoPitch_EXX_DI
	exx					; 4
	ld	a, (bc)				; 7	a = last decoded sample (volume applied)
	ld	(YM_Port0_Data), a		; 13	send it to YM
	ld	a, iyh				; 8
	add	iyl				; 8	run pitch
	jr	nc, locNoPitch_EXX_DI		; 7/12	if not pitched, branch
	DPCM_DecodeNibble1_EXX			; 27	decode next nibble
	exx					; 4
	; Cycles: 78 (playback), 52 (no pitch)
	endm

; ------------------------------------------------------------------------------

	macro	DPCM_Run_Nibble1_DI locNoPitch_EXX_DI
	exx					; 4
	add	iyl				; 8	run pitch
	ld	iyh, a				; 8
	ld	a, (bc)				; 7	a = last decoded sample (volume applied)
	ld	(YM_Port0_Data), a		; 13	send it to YM
	jr	nc, locNoPitch_EXX_DI		; 7/12	if not pitched, branch
	DPCM_DecodeNibble0_EXHLA_EXX		; 38	decode next nibble
	ld	a, e				; 4	a = buffer pos
	exx					; 4
	; Cycles: 93 (playback), 52 (no pitch)
	endm


; ------------------------------------------------------------------------------
; Checks whether readahead buffer can accept more samples
; Should be used after `DPCM_Run_Nibble1_DI`
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	regReadAheadPtrLow - Low byte of readahead position (c, e, l)
;	regValue05h - register that contains value of 05h
;
; INPUT:
;	a	= buffer position
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	DPCM_ChkReadahead	regReadAheadPtrLow, regValue05h
	sub	regReadAheadPtrLow		; 4	a = buffer position - regReadAheadPtrLow
	sub	regValue05h			; 4	a = buffer position - regReadAheadPtrLow - 5
	; Cycles: 8
	endm

; ------------------------------------------------------------------------------
; Executes playback tick/iteration in "draining" mode
; ------------------------------------------------------------------------------
; WARNING! You cannot touch `a` register in-between _Nibble0/_Nibble1 calls!
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	regReadAheadPtrLow - Low byte of readahead position (c, e, l)
;	locDrained_EXX - location to jump if drained (exx in effect!)
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	DPCM_Run_Draining2_Nibble0	regReadAheadPtrLow, locDrained_EXX, locNoPitch_EXX
	ld	a, regReadAheadPtrLow		; 4	a = read ahead position
	exx					; 4
	inc	a				; 4
	cp	e				; 4
	jr	z, locDrained_EXX		; 7/12
	ld	a, (bc)				; 7	apply volume
	ld	(YM_Port0_Data), a		; 13	send to YM
	ld	a, iyh				; 8
	add	iyl				; 8	apply pitch
	jr	nc, locNoPitch_EXX		; 7/12
	DPCM_DecodeNibble1_EXX			; 27	decode next nibble
	exx					; 4
	; Total cycles: 97 (playback), 71 (no pitch), 28 (drained)
	endm

; ------------------------------------------------------------------------------

	macro	DPCM_Run_Draining_Nibble0	locNoPitch_EXX
	exx					; 4
	ld	a, (bc)				; 7	apply volume
	ld	(YM_Port0_Data), a		; 13	send to YM
	ld	a, iyh				; 8
	add	iyl				; 8	apply pitch
	jr	nc, locNoPitch_EXX		; 7/12
	DPCM_DecodeNibble1_EXX			; 27	decode next nibble
	exx					; 4
	; Total cycles: 78 (playback), 52 (no pitch)
	endm

; ------------------------------------------------------------------------------

	; Decoding the second nibble from the same buffer doesn't need a drained check
	macro	DPCM_Run_Draining_Nibble1 locNoPitch_EXX
	exx					; 4
	add	iyl				; 8	apply pitch
	ld	iyh, a				; 8
	ld	a, (bc)				; 7	apply volume
	ld	(YM_Port0_Data), a		; 13	send to YM
	jr	nc, locNoPitch_EXX		; 7/12
	DPCM_DecodeNibble0_EXHLA_EXX		; 38	decode next nibble
	ld	a, e				; 4	a = buffer pos
	exx					; 4
	; Cycles: 93 (playback), 52 (no pitch)
	endm
