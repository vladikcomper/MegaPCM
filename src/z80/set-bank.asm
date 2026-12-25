
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; Bankswitching routines
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

	assert ($ & 0FFC7h) == 0	; must be RST-compatible offset

; ------------------------------------------------------------------------------
; Loads the specified bank
; ------------------------------------------------------------------------------
; INPUT:
;	a	= Bank id
; 
; USES:
;	af
; ------------------------------------------------------------------------------

SetBank__#CanRunEI:
.sm1:	cp	BANK_INITIAL			; 7	are we in this bank already?
	jp	nz, SetBank2__#RunsEI		; 10	if not, branch
	ret					; 10
	; Total cycles: 170 (bankswitch), 27 (same bank)

; ------------------------------------------------------------------------------
; Loads the specified bank (without checking if it's selected already)
; ------------------------------------------------------------------------------
; INPUT:
;	a	= Bank id
; 
; USES:
;	af
; ------------------------------------------------------------------------------

	alignAndCount	8		; align so it's RST-callable
SetBank2__#RunsEI:
	ld	(CurrentBank), a		; 13	update current bank (only after it's committed)
	push	hl				; 11
	di					; 4
	ld	hl, BankRegister		; 10
	rept 7				; 77 cycles
		ld	(hl), a			; 7	do pins A15-A21
		rrca				; 4
	endr
	ld	(hl), a				; 7	pin A22
	ld	(hl), l				; 7	pin A23 is always zero
	pop	hl				; 10
	ei					; 4	#RunsEI
	ret					; 10
	; Total cycles: 153

	assert $-SetBank__#CanRunEI <= 28h
