
; ==============================================================================
; ------------------------------------------------------------------------------
; Mega PCM 2.2
;
; Free space counter macros and helpers
; ------------------------------------------------------------------------------
; (c) 2023-2026, Vladikcomper
; ------------------------------------------------------------------------------

FREE_BYTES: = 0

; ------------------------------------------------------------------------------
; Reports all free bytes counted so far
; ------------------------------------------------------------------------------

	macro	ReportFreeBytes
	display	"Free bytes: ", FREE_BYTES
	endm

; ------------------------------------------------------------------------------
; `align` macro which counts padding as free bytes
; ------------------------------------------------------------------------------

	macro	alignAndCount len
.start:	= $
	align	len
.end: 	= $
FREE_BYTES: = FREE_BYTES + (.end-.start)
	endm

; ------------------------------------------------------------------------------
; `org` macro which counts padding as free bytes
; ------------------------------------------------------------------------------

	macro	orgAndCount loc
.start:	= $
	org	loc
.end: 	= $
FREE_BYTES: = FREE_BYTES + (.end-.start)
	endm

; ------------------------------------------------------------------------------
; `ds` macro which counts reserved space as free bytes
; ------------------------------------------------------------------------------

	macro	dsAndCount len
.start:	= $
	ds	len
.end	= $
FREE_BYTES: = FREE_BYTES + (.end-.start)
	endm
