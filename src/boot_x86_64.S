/* boots a misihi-nano module on x86-64: PVH entry, long mode, syscalls and faults.
   Written from the PVH boot protocol and the AMD64 manuals. */
        .section .note.misihi, "a", @note
        .long 4, 4, 18                  /* XEN_ELFNOTE_PHYS32_ENTRY */
        .asciz "Xen"
        .long misihi_entry32

        .section .bss
        .balign 4096
pml4:   .skip 4096
pdpt:   .skip 4096
pds:    .skip 4096*4
        .skip 32768
        .balign 16
boot_stack_top:
        .skip 32768
        .balign 16
fault_stack_top:
tss:    .skip 104

        .section .data
        .balign 16
gdt:    .quad 0
        .quad 0x00af9b000000ffff        /* 08: code */
        .quad 0x00cf93000000ffff        /* 10: data */
gdt_tss: .quad 0, 0                     /* 18: tss */
gdt_end:
gdtr:   .word gdt_end-gdt-1
        .quad gdt
        .balign 16
idt:    .skip 256*16
idtr:   .word 256*16-1
        .quad idt

        .section .text
        .code32
misihi_entry32:
        cld
        cli
        movl $boot_stack_top, %esp
        movl %ebx, %ebp                 /* hvm_start_info */
        movl $pdpt+3, pml4
        movl $pds+3, pdpt
        movl $pds+4096+3, pdpt+8
        movl $pds+8192+3, pdpt+16
        movl $pds+12288+3, pdpt+24
        movl $pds, %edi                 /* 4 GB, identity, pages of 2 MB */
        movl $0x83, %eax
        movl $2048, %ecx
1:      movl %eax, (%edi)
        addl $8, %edi
        addl $0x200000, %eax
        decl %ecx
        jnz 1b
        movl $0x620, %eax               /* PAE, OSFXSR, OSXMMEXCPT */
        movl %eax, %cr4
        movl $pml4, %eax
        movl %eax, %cr3
        movl $0xC0000080, %ecx
        rdmsr
        orl $0x901, %eax                /* SCE, LME, NXE */
        wrmsr
        movl $0x80010033, %eax          /* PG, WP, NE, ET, MP, PE */
        movl %eax, %cr0
        lgdtl gdtr
        ljmpl $8, $entry64

        .code64
entry64:
        movw $0x10, %ax
        movw %ax, %ds
        movw %ax, %es
        movw %ax, %ss
        xorl %eax, %eax
        movw %ax, %fs
        movw %ax, %gs
        movq $boot_stack_top, %rsp
        /* The task segment holds the stack for faults. */
        movq $fault_stack_top, %rax
        movq %rax, tss+36
        movw $104, tss+102
        movq $tss, %rax
        movw $103, gdt_tss
        movw %ax, gdt_tss+2
        shrq $16, %rax
        movb %al, gdt_tss+4
        movb $0x89, gdt_tss+5
        movb %ah, gdt_tss+7
        movw $0x18, %ax
        ltr %ax
        /* Interrupt table */
        movq $idt, %rdi
        movq $stubs, %rsi
        movl $256, %ecx
2:      movq %rsi, %rax
        movw %ax, (%rdi)
        movw $8, 2(%rdi)
        movw $0x8E01, 4(%rdi)
        shrq $16, %rax
        movw %ax, 6(%rdi)
        addq $16, %rsi
        addq $16, %rdi
        decl %ecx
        jnz 2b
        lidt idtr
        movl $0xC0000081, %ecx          /* STAR */
        xorl %eax, %eax
        movl $0x00080008, %edx
        wrmsr
        incl %ecx                       /* LSTAR */
        movq $syscall_entry, %rax
        xorl %edx, %edx
        wrmsr
        movl $0xC0000084, %ecx          /* SFMASK */
        movl $0x600, %eax
        wrmsr
        movl %ebp, %edi
        xorl %ebp, %ebp
        call misihi_start               /* returns the stack for the program */
        movq %rax, %rsp
        xorl %edx, %edx
        jmp _start

/* Same registers as Linux keeps. The frame: nr, a0..a5. */
syscall_entry:
        leaq -128(%rsp), %rsp
        pushq %rbp
        movq %rsp, %rbp
        pushq %rcx
        pushq %r11
        pushq %r9
        pushq %r8
        pushq %r10
        pushq %rdx
        pushq %rsi
        pushq %rdi
        pushq %rax
        movq %rsp, %rdi
        subq $512, %rsp
        andq $-16, %rsp
        fxsave (%rsp)
        call misihi_syscall
        fxrstor (%rsp)
        leaq -72(%rbp), %rsp
        popq %rdi                       /* nr */
        popq %rdi
        popq %rsi
        popq %rdx
        popq %r10
        popq %r8
        popq %r9
        popq %r11
        popq %rcx
        popq %rbp
        leaq 128(%rsp), %rsp
        pushq %r11
        popfq
        jmp *%rcx

        .balign 16
stubs:
        .set n, 0
        .rept 256
        .balign 16
        .if !(n == 8 || (n >= 10 && n <= 14) || n == 17 || n == 21 || n == 29 || n == 30)
        pushq $0
        .endif
        pushq $n
        jmp trap
        .set n, n+1
        .endr
trap:   pushq %rax
        pushq %rcx
        pushq %rdx
        pushq %rsi
        pushq %rdi
        pushq %r8
        pushq %r9
        pushq %r10
        pushq %r11
        movq 72(%rsp), %rdi             /* vector */
        movq 80(%rsp), %rsi             /* error code */
        movq 88(%rsp), %rdx             /* rip */
        movq %cr2, %rcx
        cld
        call misihi_trap
        popq %r11
        popq %r10
        popq %r9
        popq %r8
        popq %rdi
        popq %rsi
        popq %rdx
        popq %rcx
        popq %rax
        addq $16, %rsp
        iretq

        .globl misihi_idle
misihi_idle:
        sti
        hlt
        cli
        ret

        .globl misihi_load_map
misihi_load_map:
        movq %rdi, %cr3
        ret
        .globl misihi_flush_page
misihi_flush_page:
        invlpg (%rdi)
        ret
        .globl misihi_ticks
misihi_ticks:
        rdtsc
        shlq $32, %rdx
        orq %rdx, %rax
        ret
        .globl misihi_cpuid
misihi_cpuid:                           /* leaf, room for eax, ebx, ecx, edx */
        pushq %rbx
        movl %edi, %eax
        xorl %ecx, %ecx
        cpuid
        movl %eax, (%rsi)
        movl %ebx, 4(%rsi)
        movl %ecx, 8(%rsi)
        movl %edx, 12(%rsi)
        popq %rbx
        ret
        .globl misihi_write_msr
misihi_write_msr:                       /* register, value */
        movl %edi, %ecx
        movl %esi, %eax
        movq %rsi, %rdx
        shrq $32, %rdx
        wrmsr
        ret
        .globl misihi_random
misihi_random:                          /* 0 when the processor has none */
        pushq %rbx
        movl $1, %eax
        xorl %ecx, %ecx
        cpuid
        popq %rbx
        xorl %eax, %eax
        btl $30, %ecx
        jnc 2f
        movl $10, %edx
1:      rdrand %rax
        jc 2f
        decl %edx
        jnz 1b
        xorl %eax, %eax
2:      ret
        .globl misihi_out8
misihi_out8:
        movl %edi, %edx
        movl %esi, %eax
        outb %al, %dx
        ret
        .globl misihi_in8
misihi_in8:
        movl %edi, %edx
        xorl %eax, %eax
        inb %dx, %al
        ret
        .globl misihi_out32
misihi_out32:
        movl %edi, %edx
        movl %esi, %eax
        outl %eax, %dx
        ret
        .globl misihi_in32
misihi_in32:
        movl %edi, %edx
        inl %dx, %eax
        ret
        .globl misihi_off
misihi_off:                             /* triple fault: the machine resets, QEMU ends */
        lidt nothing
        int3
        .section .rodata
nothing: .skip 10
        /* The host reads the number: 2 has a clock for KVM, and PCI. 3 takes
           a seed for its random numbers. */
        .asciz "misihi.kernel=3"
        .section .note.GNU-stack, "", @progbits
