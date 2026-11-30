# mmu_user.s  (Group 16, test -9)
#
# M-mode code sets up two MMU segments and enters U-mode with MRET.
# The user code does allowed and forbidden accesses. The trap handler checks
# mcause and mtval (and also MMU_FADDR / MMU_FINFO) and returns.
# Result is written to TOHOST (0x80FE): 0x600D = pass, 0xBAD0 | n = fail.
#
#   segment 0 (virtual 0x0000) : BASE 0x0000, LIMIT 0x0800, R X   (code, constants)
#   segment 1 (virtual 0x4000) : BASE 0x1000, LIMIT 0x0100, R W   (user data)
#   segments 2 and 3 are not valid
#
# CSR numbers: mstatus 0x300, mtvec 0x305, mepc 0x341,
#              mcause 0x342, mtval 0x343
#
# Registers:
#   s0 = expected mcause     s1 = expected mtval      a1 = expected MMU_FINFO
#   gp = test number         tp = number of expected traps seen
#   t0, t1, t2 = temporary (the trap handler changes them)

.text

# M-mode setup
start:
    li   gp, 0
    li   tp, 0
    la   t0, handler
    csrw 0x305, t0              # mtvec

    li   t0, 0x0600             # constant that the user will read
    li   t1, 0x1234
    sh   t1, 0(t0)
    li   t0, 0x1000             # clear the first word of the user data
    sh   zero, 0(t0)

    li   t0, 0x8400             # MMU registers
    li   t1, 0x0000
    sh   t1, 0(t0)              # SEG0_BASE
    li   t1, 0x0800
    sh   t1, 2(t0)              # SEG0_LIMIT
    li   t1, 0x8005
    sh   t1, 4(t0)              # SEG0_PERM = V X R
    li   t1, 0x1000
    sh   t1, 8(t0)              # SEG1_BASE
    li   t1, 0x0100
    sh   t1, 10(t0)             # SEG1_LIMIT
    li   t1, 0x8003
    sh   t1, 12(t0)             # SEG1_PERM = V W R
    li   t1, 1
    sh   t1, 32(t0)             # MMU_CTRL.EN = 1  (0x8420)

    csrw 0x300, zero            # mstatus.MPP = U
    la   t0, user
    csrw 0x341, t0              # mepc
    mret                        # go to U-mode

# U-mode code
user:
    # test 1: allowed load from segment 0
    li   gp, 1
    li   t0, 0x0600
    lh   a0, 0(t0)
    li   t1, 0x1234
    bne  a0, t1, fail_user

    # test 2: allowed halfword store and load in segment 1
    li   gp, 2
    li   a2, 0x4000
    li   t1, 0x55AA
    sh   t1, 0(a2)
    lh   a0, 0(a2)
    bne  a0, t1, fail_user

    # test 3: allowed byte store and load at offset LIMIT-1
    li   gp, 3
    li   t1, 0x0077
    sb   t1, 255(a2)
    lbu  a0, 255(a2)
    bne  a0, t1, fail_user

    # test 4: store into read-only segment 0 (permission)
    li   gp, 4
    li   s0, 7                  # store access fault
    li   s1, 0x0600
    li   a1, 0x0210
    sh   zero, 0(s1)

    # test 5: load at offset LIMIT of segment 1
    li   gp, 5
    li   s0, 5                  # load access fault
    li   s1, 0x4100
    li   a1, 0x0101
    li   a0, 0x0AAA
    lh   a0, 0(s1)
    li   t1, 0x0AAA             # a0 must not change
    bne  a0, t1, fail_user

    # test 6: store at offset LIMIT of segment 1
    li   gp, 6
    li   s0, 7
    li   s1, 0x4100
    li   a1, 0x0111
    sh   zero, 0(s1)

    # test 7: load from segment 2 (V = 0)
    li   gp, 7
    li   s0, 5
    li   s1, 0x8000
    li   a1, 0x0402
    lh   a0, 0(s1)

    # test 8: user tries to switch the MMU off (0x8420, segment 2 is invalid)
    li   gp, 8
    li   s0, 7
    li   s1, 0x8420
    li   a1, 0x0412
    sh   zero, 0(s1)

    # test 9: jump outside the code segment (fetch fault)
    li   gp, 9
    li   s0, 1                  # instruction access fault
    li   s1, 0x0800
    li   a1, 0x0120
    jalr ra, 0(s1)              # the handler returns to the next line

    # test 10: MMU is still working after all the faults
    li   gp, 10
    lh   a0, 0(a2)
    li   t1, 0x55AA
    bne  a0, t1, fail_user

    li   a0, 0                  # tell M-mode that all user checks passed
    ecall

fail_user:
    li   a0, 1                  # tell M-mode that a user check failed
    ecall
hang_user:
    j    hang_user

#  trap handler
handler:
    csrr t0, 0x342              # mcause
    li   t1, 8
    beq  t0, t1, finish         # ECALL from U-mode: end of the test

    bne  t0, s0, fail           # wrong cause
    csrr t1, 0x343              # mtval
    bne  t1, s1, fail           # wrong address

    li   t2, 0x8422
    lh   t1, 0(t2)              # MMU_FADDR
    bne  t1, s1, fail
    lh   t1, 2(t2)              # MMU_FINFO
    bne  t1, a1, fail

    addi tp, tp, 1
    li   s0, 0                  # no more trap expected until the next test
    li   t1, 1
    beq  t0, t1, fetch_return
    csrr t1, 0x341              # data fault: skip the faulting instruction
    addi t1, t1, 4
    csrw 0x341, t1
    mret
fetch_return:
    csrw 0x341, ra              # fetch fault: go back to the caller
    mret

#  final checks
finish:
    bne  a0, zero, fail
    li   gp, 11                 # every forbidden access must have trapped
    li   t1, 6
    bne  tp, t1, fail
    li   gp, 12                 # relocated store reached physical 0x1000
    li   t0, 0x1000
    lh   t1, 0(t0)
    li   t2, 0x55AA
    bne  t1, t2, fail
    li   gp, 13                 # byte store reached physical 0x10FF
    li   t0, 0x10FF
    lbu  t1, 0(t0)
    li   t2, 0x0077
    bne  t1, t2, fail
    li   gp, 14                 # blocked store did not change physical 0x0600
    li   t0, 0x0600
    lh   t1, 0(t0)
    li   t2, 0x1234
    bne  t1, t2, fail
    li   gp, 15                 # blocked store did not switch off the MMU
    li   t0, 0x8420
    lh   t1, 0(t0)
    li   t2, 1
    bne  t1, t2, fail

pass:
    li   t1, 0x600D
    j    report
fail:
    li   t1, 0xBAD0
    or   t1, t1, gp
report:
    li   t0, 0x80FE             # TOHOST
    sh   t1, 0(t0)
done:
    j    done
