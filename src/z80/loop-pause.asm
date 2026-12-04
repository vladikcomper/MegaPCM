
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; Pause loop program
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

PauseLoop:
	di

	TraceMsg "Entering PauseLoop"

	ld	a, (LoopId)
	ld	(LoopIdCopy), a
	ld	a, LOOP_PAUSE
	ld	(LoopId), a

	; WARNING! Always backup all registers except for `af`!
	push	hl
	; FIXME: Push VBlank routine to stack?
	ld	hl, (VBlankRoutine)
	ld	(VBlankRoutineCopy), hl
	ld	hl, PauseLoop_VBlank
	ld	(VBlankRoutine), hl
	pop	hl

	jp	WaitVBlank_NR

; ------------------------------------------------------------------------------
; Pause loop: VBlank phase
; ------------------------------------------------------------------------------

PauseLoop_VBlank:
	; WARNING! Reused code from `CalibrationLoop`
	; Alter cycles to your liking

	; We need to spend total of 20008 cycles in VBlank
	; Jump code below takes 89 cycles and each routine takes 62 cycles
	; Thus, we need to waste: 20008 - 89 - 62 = 19857
	push	hl					; 11
	ld	hl, 19857-10-11-10			; 10
	call	WasteCycles				; 19857-10-11-10
	pop	hl					; 10

	; NOTE: We can't simply call `rst ProcessCommandInput`, because this
	; loop handles pause/unpause commands differently (otherwise pause
	; command would cause a recursion)
	ld	a, (CommandInput)			; 13	a = command
	or	a					; 4	is command > 00h?
	jr	z, .Unpause				; 7/12	if not, branch
	call	m, ProcessCommandInput2.Sample		;	this may just return (with a=0 and command reset) if sample is lower priority ...
	dec	a					; 	is command 01h (`COMMAND_STOP`)?
	jp	z, StopSamplePlayback_NR		; 	if yes, stop playback
	ld	a, COMMAND_PAUSE			;	otherwise command is 02h (`COMMAND_PAUSE`) or 03h..7Fh (unsupported) or ignored low-priority sample ...
	ld	(CommandInput), a			;	... so we just fallback to `COMMAND_PAUSE`

.Done:
	ei						; 4	enable interrupts
	ret						; 10	wait until next VBlank

; ------------------------------------------------------------------------------
.Unpause:
	push	hl
	ld	hl, (VBlankRoutineCopy)			; restore previous VBlank routine
	ld	(VBlankRoutine), hl			; ''
	pop	hl
	ld	a, (LoopIdCopy)				; restore previous loop id
	ld	(LoopId), a				; ''

	inc	sp					; skip return address
	inc	sp					; ''
	ret						; return to caller
