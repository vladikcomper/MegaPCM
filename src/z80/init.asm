
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; Driver initialization routine
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

InitDriver:
	; Initialize stack
	ld	sp, Stack

	; Initialize various modules
	SetBank_Init
	CycleWaster_Init

	; Enter calibration loop, which lasts 3-4 frames
	call	CalibrationLoop

	; Initialize panning
	assert SFXPanInput == PanInput+1		; `PanInput` and `SFXPanInput` should follow each other in memory
	assert (SFXPanInput>>8) == (PanInput>>8)	; both should be in the same 256-byte block for the code below to work

	ld	hl, PanInput
	ld	a, 0C0h
	ld	(hl), a
	inc	l
	ld	(hl), a

	; Mark driver as ready for operation
	ld	a, 'R'
	ld	(DriverReady), a

	jp	IdleLoop
