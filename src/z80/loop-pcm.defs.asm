
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; Inline functions for PCM playback
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

; ------------------------------------------------------------------------------
; Apply calibration for inaccurate emulators
; ------------------------------------------------------------------------------
; NOTE: This is called when finishing `CalibrationLoop`, only if calibration
; is required. Calibration cannot be reverted.
; ------------------------------------------------------------------------------

	macro	PCMLoop_ApplyCalibration
	ld	hl, PCMLoop_NormalPhase.sm1+1
	ld	(hl), PCMLoop_NormalPhase_NoCycleStealing&0FFh
	inc	hl
	ld	(hl), PCMLoop_NormalPhase_NoCycleStealing>>8
	endm

; ------------------------------------------------------------------------------
; Initializes playback registers
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	readaheadPtr	- Initial readahead buffer pointer
; 
; OUTPUT:
;	iyl	= Pitch
;	a'	= Pitch counter
;	bc'	= Volume table
;	de'	= YM Port 0 data
;	hl'	= Playback position (in SampleBuffer)
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	PCM_Init_DI readaheadPtr
	exx					; 4
	ex	af, af'				; 4
	xor	a				; 4	a' = 0
	ex	af, af'				; 4
	PCM_LoadVolume_EXX			; 45	bc = volume table
	PCM_LoadPitch				; 21	iyl = pitch
	ld	hl, readaheadPtr		; 10	hl = readaheadPtr
	ld	de, YM_Port0_Data		; 10	de = YM_Port0_Data
	exx					; 4
	; Cycles: 106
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

	macro	PCM_LoadPitch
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

	macro	PCM_LoadVolume_EXX
	ld	bc, (ActiveSample+sActiveSample.volumeInputPtr)	; 20
	ld	a, (bc)						; 7
	and	0Fh						; 7
	add	VolumeTables>>8					; 7
	ld	b, a						; 4	bc = volume table
	; Cycles: 45
	endm

; ------------------------------------------------------------------------------
; Executes playback tick/iteration in "normal" mode (playback + readahead)
; ------------------------------------------------------------------------------
; INPUT:
;	iyl	= Pitch value
;
; OUTPUT:
;	af	= buffer position
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	PCM_Run_DI
	exx					; 4
	ld	c, (hl)				; 7	load sample
	ld	a, (bc)				; 7	apply volume
	ld	(de), a				; 7	send it to YM
	ex	af, af'				; 4
	add	iyl				; 8	should we apply pitch?
	jr	nc, .noPitch			; 7/12	if not, branch
	inc	l				; 4	advance playback pointer
.noPitch:
	ex	af, af'				; 4
	ld	a, l				; 4	a = buffer position
	exx					; 4
	; Cycles: 60-61 (playback)
	endm

; ------------------------------------------------------------------------------
; Checks whether readahead buffer can accept more samples
; Should be used after `PCM_Run_DI`
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	regReadAheadPtrLow - Low byte of readahead position (c, e, l)
;	regValue05h - register that contains value of 05h
;
; INPUT:
;	af	= buffer position
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	PCM_ChkReadaheadOk	regReadAheadPtrLow, regValue05h
	sub	regReadAheadPtrLow		; 4	a = buffer position - regReadAheadPtrLow
	sub	regValue05h			; 4	a = buffer position - regReadAheadPtrLow - 5
	; Cycles: 8
	endm

; ------------------------------------------------------------------------------
; Executes playback tick/iteration in "draining" mode
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	regReadAheadPtrLow - Low byte of readahead position (c, e, l)
;	locDrained_EXX - location to jump if drained (exx in effect!)
;
; INPUT:
;	iyl	= Pitch value
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	PCM_Run_Draining	regReadAheadPtrLow, locDrained_EXX
	ld	a, regReadAheadPtrLow		; 4	a = read ahead position
	exx					; 4
	cp	l				; 4
	jr	z, locDrained_EXX		; 7/12
	ld	c, (hl)				; 7	load sample
	ld	a, (bc)				; 7	apply volume
	ld	(de), a				; 7	send it to YM
	ex	af, af'				; 4
	add	iyl				; 8	should we apply pitch?
	jr	nc, .noPitch			; 7/12	if not, branch
	inc	l				; 4	advance playback pointer
.noPitch:
	ex	af, af'				; 4
	exx					; 4
	; Total cycles: 71-72 (playback), 24 (drained)
	endm

; ------------------------------------------------------------------------------
; Executes playback tick/iteration in "draining" mode (no-sync version)
; ------------------------------------------------------------------------------
; ARGUMENTS:
;	regReadAheadPtrLow - Low byte of readahead position (c, e, l)
;
; OUTPUT:
;	iyl	= Pitch value
;
; USES:
;	af, Shadow registers
; ------------------------------------------------------------------------------

	macro	PCM_Run_Draining_NoSync	regReadAheadPtrLow
	ld	a, regReadAheadPtrLow		; 4	a = read ahead position
	exx					; 4
	cp	l				; 4
	jr	z, .drained			; 7/12
	ld	c, (hl)				; 7	load sample
	ld	a, (bc)				; 7	apply volume
	ld	(de), a				; 7	send it to YM
	ex	af, af'				; 4
	add	iyl				; 8	should we apply pitch?
	jr	nc, .noPitch			; 7	if not, branch
	inc	l				; 4	advance playback pointer
.noPitch:
	ex	af, af'				; 4
.drained:
	exx					; 4
	; Total cycles: 71-72 (playback), 28 (drained)
	endm
