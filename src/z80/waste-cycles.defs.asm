
	macro CycleWaster_Init
	ld	hl, 00h			; 10
	ld	(hl), 0C9h		; 10	place `RET` instruction
	endm

	macro waste21Cycles
	rst	00h			; 21
	endm
