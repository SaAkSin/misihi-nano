/* boots a misihi-nano module on ARM64: the Image protocol of Linux, page tables,
   system calls and faults. Written from the boot protocol and the ARM manual. */
        .arch armv8.5-a+rng

        /* image.py finds the entry here. The note also keeps the kernel in the file. */
        .section .note.misihi, "a", %note
        .long 7, 8, 1
        .asciz "misihi"
        .byte 0
        .quad misihi_image_entry

        .section .bss
        .balign 4096
l1:     .skip 4096
l2:     .skip 4096
        .skip 32768
        .balign 16
boot_stack_top:
        .skip 32768
        .balign 16
fault_stack_top:
image_phys: .skip 8

        .text
        .globl misihi_image_entry
misihi_image_entry:                     /* physical address, no MMU, x0 = device tree */
        msr daifset, #15
        mov x20, x0
        adrp x1, l1
        adrp x2, l2
        adrp x21, __ehdr_start          /* where the image is */
        add x3, x2, #3
        str x3, [x1]                    /* the first GB: l2 */
        mov x3, #0x40000000             /* the second: memory */
        movk x3, #0x705
        str x3, [x1, #8]
        add x4, x2, #16                 /* the image at 0x400000 */
        mov x5, #0x705
        orr x5, x5, x21
        mov x6, #30
1:      str x5, [x4], #8
        add x5, x5, #0x200000
        subs x6, x6, #1
        b.ne 1b
        add x4, x2, #(64*8)             /* devices from 0x08000000 */
        mov x5, #0x08000000
        movk x5, #0x401
        mov x6, #17
2:      str x5, [x4], #8
        add x5, x5, #0x200000
        subs x6, x6, #1
        b.ne 2b
        dsb sy
        mov x4, x1                      /* old lines of the cache away */
        add x5, x1, #8192
3:      dc ivac, x4
        add x4, x4, #16
        cmp x4, x5
        b.lo 3b
        dsb sy
        mov x4, #0xff00
        msr mair_el1, x4
        ldr x4, =0x200803519            /* 39 bits, 4 KB, cached, no upper half, 40 bits physical */
        msr tcr_el1, x4
        msr ttbr0_el1, x1
        tlbi vmalle1
        dsb sy
        isb
        mrs x4, sctlr_el1
        mov x5, #0x1005                 /* MMU, caches */
        orr x4, x4, x5
        bic x4, x4, #2                  /* no alignment check */
        msr sctlr_el1, x4
        isb
        ldr x4, =5f
        br x4
5:      mov x4, #(3 << 20)
        msr cpacr_el1, x4
        ldr x4, =vectors
        msr vbar_el1, x4
        isb
        ldr x4, =boot_stack_top
        mov sp, x4
        ldr x4, =image_phys
        str x21, [x4]
        mov x0, x20
        mov x29, #0
        bl misihi_start
        mov sp, x0
        b _start

        .balign 2048
vectors:
        .rept 4
        .balign 128
        b fault
        .endr
        .balign 128
        b sync
        .rept 11
        .balign 128
        b fault
        .endr
        .balign 128
sync:   msr tpidr_el1, x0
        mrs x0, esr_el1
        lsr x0, x0, #26
        cmp x0, #0x15
        b.ne fault
        mrs x0, tpidr_el1
        sub sp, sp, #(176+512)
        str x8, [sp]
        stp x0, x1, [sp, #8]
        stp x2, x3, [sp, #24]
        stp x4, x5, [sp, #40]
        stp x6, x7, [sp, #56]
        stp x9, x10, [sp, #72]
        stp x11, x12, [sp, #88]
        stp x13, x14, [sp, #104]
        stp x15, x16, [sp, #120]
        stp x17, x18, [sp, #136]
        str x30, [sp, #152]
        mrs x9, elr_el1
        mrs x10, spsr_el1
        stp x9, x10, [sp, #160]
        add x9, sp, #176
        .irp n, 0,2,4,6,8,10,12,14,16,18,20,22,24,26,28
        .set m, \n+1
        stp q\n, q31, [x9], #32
        .endr
        sub x9, x9, #480
        .irp n, 1,3,5,7,9,11,13,15,17,19,21,23,25,27,29
        str q\n, [x9, #16]
        add x9, x9, #32
        .endr
        stp q30, q31, [x9]
        mov x0, sp
        bl misihi_syscall
        add x9, sp, #176
        .irp n, 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
        ldr q\n, [x9], #16
        .endr
        ldp x9, x10, [sp, #160]
        msr elr_el1, x9
        msr spsr_el1, x10
        ldr x8, [sp]
        ldr x1, [sp, #16]
        ldp x2, x3, [sp, #24]
        ldp x4, x5, [sp, #40]
        ldp x6, x7, [sp, #56]
        ldp x9, x10, [sp, #72]
        ldp x11, x12, [sp, #88]
        ldp x13, x14, [sp, #104]
        ldp x15, x16, [sp, #120]
        ldp x17, x18, [sp, #136]
        ldr x30, [sp, #152]
        add sp, sp, #(176+512)
        eret

fault:  ldr x4, =fault_stack_top
        mov sp, x4
        mrs x1, esr_el1
        lsr x0, x1, #26
        mrs x2, elr_el1
        mrs x3, far_el1
        bl misihi_trap
        b .

        .globl misihi_phys_of
misihi_phys_of:
        mov x1, #0x40000000
        cmp x0, x1
        b.hs 1f
        ldr x1, =image_phys
        ldr x1, [x1]
        add x0, x0, x1
        sub x0, x0, #0x400000
1:      ret
        .globl misihi_idle
misihi_idle:
        dsb sy
        wfi
        ret
        .globl misihi_load_map
misihi_load_map:
        dsb ish
        msr ttbr0_el1, x0
        isb
        tlbi vmalle1
        dsb ish
        isb
        ret
        .globl misihi_flush_page
misihi_flush_page:
        dsb ish
        lsr x0, x0, #12
        tlbi vaae1is, x0
        dsb ish
        isb
        ret
        .globl misihi_flush_code
misihi_flush_code:                      /* the processor reads the changed instruction */
        dc cvau, x0
        dsb ish
        ic ivau, x0
        dsb ish
        isb
        ret
        .globl misihi_ticks
misihi_ticks:
        isb
        mrs x0, cntvct_el0
        ret
        .globl misihi_tick_rate
misihi_tick_rate:
        mrs x0, cntfrq_el0
        ret
        .globl misihi_random
misihi_random:
        mrs x1, id_aa64isar0_el1
        lsr x1, x1, #60
        mov x0, #0
        cbz x1, 1f
        mrs x0, rndr
        b.ne 1f
        mov x0, #0
1:      ret
        .globl misihi_phdr_count
misihi_phdr_count:                      /* image.py leaves it in the header */
        mov x0, #0x400000
        ldr x0, [x0, #32]
        ret
        .globl misihi_off
misihi_off:
        ldr x0, =0x84000008             /* PSCI SYSTEM_OFF */
        hvc #0
        b .
        .section .note.GNU-stack, "", %progbits
        /* The host reads the number. */
        .section .text
        .asciz "misihi.kernel=3"
        .balign 4
