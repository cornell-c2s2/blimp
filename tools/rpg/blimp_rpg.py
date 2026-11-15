#!/usr/bin/env python3
"""
blimp_rpg.py: constrained-random program generator for BLIMP (RV32IM +
mscratch CSR access + ecall/mret). Writes a program file that
BlimpV10_rpg_test loads with the in-process assembler and ISS.

Guarantees, so every program runs safely on both models:
  - Terminates: branches and jumps only go forward; loops are bounded by a
    reserved counter (x28) and nothing jumps into a loop from outside.
  - Memory: loads and stores use the reserved bases x30 (data region) and
    x31 (SRAM window) with naturally aligned offsets inside fully
    initialized regions. Nothing touches the MMIO space.
  - Traps: ecall goes to a handler at 0x7000 that returns to mepc + 4 and
    only uses x29.
  - Signature: the program ends by loading every word of the data (and
    SRAM) region, so the final memory contents appear in the commit trace,
    then hits an end marker (a jump to itself, listed on an 'end' line).

Example:
  blimp_rpg.py --seed 7 --length 500 --pool 4 --weight branch=15 \\
               --loop-pct 5 --sram-pct 20 --out prog.txt
"""

import argparse
import random
import sys

CODE_BASE = 0x0000
HANDLER   = 0x7000
DATA_BASE = 0x10000          # x30
SRAM_BASE = 0x80000000       # x31, future off-chip SRAM window
REGION    = 2048             # bytes per region (fits the 12-bit offset)

R_LOOP, R_SCRATCH, R_DATA, R_SRAM = 28, 29, 30, 31
RESERVED = {R_LOOP, R_SCRATCH, R_DATA, R_SRAM}

DEFAULT_WEIGHTS = {
    "alu": 25, "alui": 20, "upper": 3, "mul": 6, "div": 4,
    "load": 12, "store": 10, "branch": 10, "jump": 3, "csr": 2, "ecall": 1,
}

ALU   = ["add", "sub", "and", "or", "xor", "sll", "srl", "sra", "slt", "sltu"]
ALUI  = ["addi", "andi", "ori", "xori", "slti", "sltiu"]
SHIFT = ["slli", "srli", "srai"]
MUL   = ["mul", "mulh", "mulhu", "mulhsu"]
DIV   = ["div", "divu", "rem", "remu"]
LOAD  = {"lb": 1, "lh": 2, "lw": 4, "lbu": 1, "lhu": 2}
STORE = {"sb": 1, "sh": 2, "sw": 4}
BR    = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]
CSR_MSCRATCH = 0x340


class Insn:
    """One instruction slot. Branch-like slots carry a target index that is
    resolved to an absolute address once the program layout is final."""

    def __init__(self, text, target=None, kind="other"):
        self.text   = text      # may contain {T} (absolute target address)
        self.target = target    # index of the target slot, or None
        self.kind   = kind


class Generator:
    def __init__(self, args):
        self.a      = args
        self.rng    = random.Random(args.seed)
        self.code   = []
        self.weights = dict(DEFAULT_WEIGHTS)
        for w in args.weight:
            k, v = w.split("=")
            if k not in self.weights:
                sys.exit(f"unknown weight category '{k}' (known: {', '.join(self.weights)})")
            self.weights[k] = int(v)
        usable = [r for r in range(1, 28)]
        self.rng.shuffle(usable)
        self.pool = sorted(usable[:max(1, min(args.pool, len(usable)))])

    # -- register choice -------------------------------------------------

    def rd(self):
        if self.rng.randrange(100) < self.a.x0_pct:
            return 0
        return self.rng.choice(self.pool)

    def rs(self):
        if self.rng.randrange(100) < self.a.x0_pct:
            return 0
        return self.rng.choice(self.pool)

    # -- one random instruction (no control flow) ------------------------

    def pick_category(self, allowed):
        cats = [c for c in allowed if self.weights.get(c, 0) > 0]
        if not cats:
            return "alu"
        return self.rng.choices(cats, weights=[self.weights[c] for c in cats])[0]

    def mem_base(self):
        if self.rng.randrange(100) < self.a.sram_pct:
            return R_SRAM
        return R_DATA

    def straight(self, cat):
        r = self.rng
        if cat == "alu":
            return Insn(f"{r.choice(ALU)} x{self.rd()}, x{self.rs()}, x{self.rs()}")
        if cat == "alui":
            if r.randrange(4) == 0:
                return Insn(f"{r.choice(SHIFT)} x{self.rd()}, x{self.rs()}, {r.randrange(32)}")
            return Insn(f"{r.choice(ALUI)} x{self.rd()}, x{self.rs()}, {r.randrange(-2048, 2048)}")
        if cat == "upper":
            op = r.choice(["lui", "auipc"])
            return Insn(f"{op} x{self.rd()}, 0x{r.randrange(1 << 20):05x}")
        if cat == "mul":
            return Insn(f"{r.choice(MUL)} x{self.rd()}, x{self.rs()}, x{self.rs()}")
        if cat == "div":
            return Insn(f"{r.choice(DIV)} x{self.rd()}, x{self.rs()}, x{self.rs()}")
        if cat == "load":
            op, size = r.choice(list(LOAD.items()))
            off = r.randrange(0, REGION // size) * size
            off = min(off, 2048 - size)
            return Insn(f"{op} x{self.rd()}, {off}(x{self.mem_base()})", kind="load")
        if cat == "store":
            op, size = r.choice(list(STORE.items()))
            off = r.randrange(0, REGION // size) * size
            off = min(off, 2048 - size)
            return Insn(f"{op} x{self.rs()}, {off}(x{self.mem_base()})", kind="store")
        if cat == "csr":
            if r.randrange(2):
                op = r.choice(["csrrw", "csrrs", "csrrc"])
                return Insn(f"{op} x{self.rd()}, 0x{CSR_MSCRATCH:03x}, x{self.rs()}")
            op = r.choice(["csrrwi", "csrrsi", "csrrci"])
            return Insn(f"{op} x{self.rd()}, 0x{CSR_MSCRATCH:03x}, {r.randrange(32)}")
        if cat == "ecall":
            return Insn("ecall", kind="ecall")
        raise ValueError(cat)

    # -- a straight-line segment with forward control flow ----------------

    def segment(self, n, allow_ecall=True):
        """n slots. Branches/jumps target a later slot of this segment or
        the slot right after it (index n), never outside."""
        cats = [c for c in self.weights if c not in ("branch", "jump")]
        if not allow_ecall:
            cats.remove("ecall")
        slots = []
        i = 0
        while i < n:
            remaining = n - i
            cat = self.pick_category(cats + ["branch", "jump"])
            skip = self.rng.randint(1, self.a.max_skip)
            if cat == "branch" and remaining >= 2:
                tgt = i + 1 + min(skip, remaining - 1)
                op = self.rng.choice(BR)
                slots.append(Insn(f"{op} x{self.rs()}, x{self.rs()}, {{T}}", tgt, "branch"))
                i += 1
            elif cat == "jump" and remaining >= 3:
                if self.rng.randrange(2):
                    tgt = i + 1 + min(skip, remaining - 1)
                    slots.append(Insn(f"jal x{self.rd()}, {{T}}", tgt, "jal"))
                    i += 1
                else:
                    # auipc t, 0 ; jalr rd, t, (target - pc_of_auipc)
                    t = self.rng.choice(self.pool)
                    tgt = i + 2 + min(skip, remaining - 2)
                    slots.append(Insn(f"auipc x{t}, 0x00000"))
                    slots.append(Insn(f"jalr x{self.rd()}, x{t}, {{R}}", tgt, "jalr"))
                    i += 2
            else:
                slots.append(self.straight(self.pick_category(cats)))
                i += 1
        # Never land on the jalr of an auipc+jalr pair: skipping its auipc
        # would jump through a stale register (found by the first batch:
        # the program jumped to an arbitrary address and never ended).
        # Move such targets back to the auipc.
        for s in slots:
            if s.target is not None and s.target < len(slots) and slots[s.target].kind == "jalr":
                s.target -= 1
        return slots

    def place(self, slots):
        """Append a segment, rebasing its local target indices."""
        base = len(self.code)
        for s in slots:
            if s.target is not None:
                s.target += base
            self.code.append(s)

    # -- program -----------------------------------------------------------

    def li(self, reg, value):
        value &= 0xFFFFFFFF
        lo = value & 0xFFF
        if lo >= 0x800:
            lo -= 0x1000
        hi = ((value - lo) >> 12) & 0xFFFFF
        return [Insn(f"lui x{reg}, 0x{hi:05x}"), Insn(f"addi x{reg}, x{reg}, {lo}")]

    def build(self):
        a, r = self.a, self.rng

        # Preamble: bases, trap vector, random initial register values.
        pre = self.li(R_DATA, DATA_BASE) + self.li(R_SRAM, SRAM_BASE)
        pre += self.li(R_SCRATCH, HANDLER)
        pre.append(Insn(f"csrrw x0, 0x305, x{R_SCRATCH}"))          # mtvec
        for reg in self.pool:
            pre += self.li(reg, r.randrange(1 << 32))
        self.place(pre)

        # Body: straight segments and bounded loops, length instructions total.
        left = a.length
        while left > 0:
            if left >= 8 and r.randrange(100) < a.loop_pct:
                body_n = min(left - 3, r.randint(3, 12))
                iters  = r.randint(1, a.loop_iters)
                self.place([Insn(f"addi x{R_LOOP}, x0, {iters}")])
                head = len(self.code)
                body = self.segment(body_n, allow_ecall=True)
                # Branches in the body may land on the decrement (index body_n).
                self.place(body)
                self.place([Insn(f"addi x{R_LOOP}, x{R_LOOP}, -1")])
                back = Insn(f"bne x{R_LOOP}, x0, {{T}}", None, "loop")
                back.target = head
                self.code.append(back)
                left -= body_n + 3
            else:
                n = min(left, r.randint(4, 24))
                self.place(self.segment(n))
                left -= n

        # Signature: load every word of each region in use.
        self.sig_index = len(self.code)
        sig = []
        for base_reg, used in ((R_DATA, True), (R_SRAM, a.sram_pct > 0)):
            if used:
                for off in range(0, REGION, 4):
                    sig.append(Insn(f"lw x{R_SCRATCH}, {off}(x{base_reg})", kind="load"))
        self.place(sig)

        # End marker: a jump to itself. The test stops once it retires.
        self.end_index = len(self.code)
        end = Insn("jal x0, {T}", None, "end")
        end.target = self.end_index
        self.code.append(end)

        if CODE_BASE + 4 * len(self.code) > HANDLER:
            sys.exit(f"program too long ({len(self.code)} instructions); lower --length")

    def emit(self, out):
        a = self.a
        print(f"# blimp_rpg seed={a.seed} length={a.length} pool={a.pool} pool_regs="
              + ",".join(f"x{p}" for p in self.pool), file=out)
        print(f"# argv: {' '.join(sys.argv[1:])}", file=out)
        print(f"# weights: {self.weights}", file=out)

        for i, s in enumerate(self.code):
            pc = CODE_BASE + 4 * i
            text = s.text
            if s.target is not None:
                tpc = CODE_BASE + 4 * s.target
                text = text.replace("{T}", f"0x{tpc:x}")
                text = text.replace("{R}", str(tpc - (pc - 4)))
            print(f"asm {pc:08x} {text}", file=out)

        print(f"end {CODE_BASE + 4 * self.end_index:08x}", file=out)
        print(f"# signature {CODE_BASE + 4 * self.sig_index:08x}", file=out)

        # Trap handler: mepc += 4, return. Uses only x29.
        handler = [f"csrrs x{R_SCRATCH}, 0x341, x0",
                   f"addi x{R_SCRATCH}, x{R_SCRATCH}, 4",
                   f"csrrw x0, 0x341, x{R_SCRATCH}",
                   "mret"]
        for i, t in enumerate(handler):
            print(f"asm {HANDLER + 4 * i:08x} {t}", file=out)

        # Data: every word of each region, random.
        for base in (DATA_BASE, SRAM_BASE) if a.sram_pct > 0 else (DATA_BASE,):
            for off in range(0, REGION, 4):
                print(f"data {base + off:08x} {self.rng.randrange(1 << 32):08x}", file=out)


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--length", type=int, default=300, help="random instructions in the body")
    p.add_argument("--pool", type=int, default=6, help="registers used (from x1..x27)")
    p.add_argument("--x0-pct", type=int, default=5)
    p.add_argument("--weight", action="append", default=[], metavar="CAT=N",
                   help="category weight: " + ", ".join(DEFAULT_WEIGHTS))
    p.add_argument("--max-skip", type=int, default=4, help="max instructions a branch skips")
    p.add_argument("--loop-pct", type=int, default=5, help="chance a block is a bounded loop")
    p.add_argument("--loop-iters", type=int, default=4)
    p.add_argument("--sram-pct", type=int, default=0, help="share of memory ops using the SRAM window")
    p.add_argument("--out", default="-")
    args = p.parse_args()

    g = Generator(args)
    g.build()
    out = sys.stdout if args.out == "-" else open(args.out, "w")
    g.emit(out)
    if out is not sys.stdout:
        out.close()


if __name__ == "__main__":
    main()
