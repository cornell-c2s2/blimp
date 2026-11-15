#!/usr/bin/env python3
"""
rpg_coverage.py: core-level functional coverage from rpg commit traces.

Replays each commit trace (written by BlimpV10_rpg_test +trace_out=) against
its program file and reports, per coverpoint, which bins were hit, with
counts summed over every run given.

Because every register write is in the trace, the architectural register
values are rebuilt as the replay goes, so value-dependent bins (divide by
zero, signed overflow, branch outcomes) are possible from the trace alone.

Usage:
  rpg_coverage.py <rpg_out dir>            # pairs prog_s<N>.txt with trace_s<N>_suite*.txt
  rpg_coverage.py --prog P --trace T [...]

Coverpoints that need microarchitectural state (free-list occupancy,
younger writers at a flush, store-queue occupancy) are not visible in the
commit trace; they come from the rename / store-queue monitors in a
full-core environment (see DESIGN.md, coverage plan).
"""

import argparse
import collections
import glob
import os
import re
import sys

LOADS  = {"lb": 1, "lh": 2, "lw": 4, "lbu": 1, "lhu": 2}
STORES = {"sb": 1, "sh": 2, "sw": 4}
BRANCH = {"beq", "bne", "blt", "bge", "bltu", "bgeu"}
CATEGORY = {
    **{m: "alu" for m in "add sub and or xor sll srl sra slt sltu".split()},
    **{m: "alui" for m in "addi andi ori xori slti sltiu slli srli srai".split()},
    "lui": "upper", "auipc": "upper",
    **{m: "mul" for m in "mul mulh mulhu mulhsu".split()},
    **{m: "div" for m in "div divu rem remu".split()},
    **{m: "load" for m in LOADS}, **{m: "store" for m in STORES},
    **{m: "branch" for m in BRANCH}, "jal": "jump", "jalr": "jump",
    **{m: "csr" for m in "csrrw csrrs csrrc csrrwi csrrsi csrrci".split()},
    "ecall": "trap", "mret": "trap",
}
SRAM_BASE_REG = 31
REG = re.compile(r"x(\d+)")


def bucket_raw(d):
    if d is None:  return "none"
    if d == 1:     return "1"
    if d == 2:     return "2"
    if d <= 4:     return "3-4"
    if d <= 8:     return "5-8"
    return "9+"


class Cov:
    """Coverpoints with an explicit list of expected bins, so holes show."""

    def __init__(self):
        self.points = collections.OrderedDict()

    def define(self, name, bins):
        self.points[name] = collections.OrderedDict((b, 0) for b in bins)

    def hit(self, name, b):
        d = self.points[name]
        d[b] = d.get(b, 0) + 1

    def report(self):
        total = covered = 0
        for name, bins in self.points.items():
            hit = sum(1 for v in bins.values() if v > 0)
            total += len(bins); covered += hit
            print(f"{name:22s} {hit:3d}/{len(bins):<3d} {100.0 * hit / len(bins):6.1f}%  " +
                  "  ".join(f"{b}:{v}" for b, v in bins.items()))
        print(f"{'TOTAL':22s} {covered:3d}/{total:<3d} {100.0 * covered / total:6.1f}%")
        holes = [f"{n}.{b}" for n, bins in self.points.items() for b, v in bins.items() if v == 0]
        if holes:
            print("holes: " + ", ".join(holes))


def make_cov():
    c = Cov()
    c.define("category",       ["alu", "alui", "upper", "mul", "div", "load", "store",
                                "branch", "jump", "csr", "trap"])
    c.define("raw_distance",   ["1", "2", "3-4", "5-8", "9+", "none"])
    c.define("branch_outcome", [f"{m}.{o}" for m in sorted(BRANCH) for o in ("taken", "not")])
    c.define("jump_kind",      ["jal.link", "jal.x0", "jalr.link", "jalr.x0"])
    c.define("div_special",    ["div0", "div_overflow", "normal"])
    c.define("store_lanes",    ["sb.0", "sb.1", "sb.2", "sb.3", "sh.0", "sh.2", "sw.0"])
    c.define("load_lanes",     ["b.0", "b.1", "b.2", "b.3", "h.0", "h.2", "w.0"])
    c.define("mem_window",     ["data.load", "data.store", "sram.load", "sram.store"])
    c.define("dest_x0",        ["x0", "other"])
    c.define("same_dest_b2b",  ["yes", "no"])
    c.define("trap",           ["ecall", "mret"])
    c.define("flush_after",    ["branch", "jump", "trap"])
    return c


def load_prog(path):
    """pc -> text for the random body only. Instructions from the
    '# signature <addr>' line on (end-of-test loads) are left out so they do
    not swamp the load and dependency bins."""
    prog, sig = {}, None
    for line in open(path):
        if line.startswith("asm "):
            _, addr, text = line.split(None, 2)
            prog[int(addr, 16)] = text.strip()
        elif line.startswith("# signature "):
            sig = int(line.split()[2], 16)
    if sig is not None:
        prog = {pc: t for pc, t in prog.items() if pc < sig or pc >= 0x7000}
    return prog


def parse(text):
    """mnemonic, rd, [sources], immediate-ish fields for memory ops."""
    m = text.split()[0]
    regs = [int(r) for r in REG.findall(text)]
    if m in STORES:                  # sw rs2, off(rs1)
        off = int(text.split(",")[1].split("(")[0])
        return m, None, regs, off, regs[1]
    if m in LOADS:                   # lw rd, off(rs1)
        off = int(text.split(",")[1].split("(")[0])
        return m, regs[0], regs[1:], off, regs[1]
    if m in BRANCH:
        return m, None, regs, None, None
    if m in ("lui", "auipc", "jal"):
        return m, regs[0], [], None, None
    if m in ("ecall", "mret"):
        return m, None, [], None, None
    if m.startswith("csrr") and m.endswith("i"):
        return m, regs[0], [], None, None
    return m, regs[0], regs[1:], None, None


def replay(cov, prog, trace_path):
    regs = [0] * 32
    last_write = {}           # reg -> retirement index
    prev_dest = None
    rows = [l.split() for l in open(trace_path) if l.strip()]
    for k, row in enumerate(rows):
        idx, pc, wen, waddr, wdata = int(row[0]), int(row[1], 16), row[2] == "1", int(row[3]), int(row[4], 16)
        text = prog.get(pc)
        if text is None:
            continue
        m, rd, srcs, off, base = parse(text)
        cat = CATEGORY.get(m)
        if cat:
            cov.hit("category", cat)

        for s in srcs:
            if s == 0:
                continue
            cov.hit("raw_distance", bucket_raw(idx - last_write[s] if s in last_write else None))

        nxt = int(rows[k + 1][1], 16) if k + 1 < len(rows) else None
        redirected = nxt is not None and nxt != pc + 4

        if m in BRANCH:
            cov.hit("branch_outcome", f"{m}.{'taken' if redirected else 'not'}")
        if m in ("jal", "jalr"):
            cov.hit("jump_kind", f"{m}.{'x0' if rd == 0 else 'link'}")
        if redirected:
            cov.hit("flush_after", "branch" if m in BRANCH else "jump" if m in ("jal", "jalr")
                    else "trap" if m in ("ecall", "mret") else "trap")
        if m in ("ecall", "mret"):
            cov.hit("trap", m)

        if cat == "div":
            a, b = regs[srcs[0]], regs[srcs[1]]
            if b == 0:
                cov.hit("div_special", "div0")
            elif m in ("div", "rem") and a == 0x80000000 and b == 0xFFFFFFFF:
                cov.hit("div_special", "div_overflow")
            else:
                cov.hit("div_special", "normal")

        if m in STORES or m in LOADS:
            addr = (regs[base] + off) & 0xFFFFFFFF
            size = STORES.get(m) or LOADS.get(m)
            lane = addr % 4
            if m in STORES:
                cov.hit("store_lanes", f"{m}.{lane}")
            else:
                cov.hit("load_lanes", f"{'bhw'[ {1: 0, 2: 1, 4: 2}[size] ]}.{lane}")
            win = "sram" if base == SRAM_BASE_REG else "data"
            cov.hit("mem_window", f"{win}.{'store' if m in STORES else 'load'}")

        if rd is not None:
            cov.hit("dest_x0", "x0" if rd == 0 else "other")
            if rd != 0:
                cov.hit("same_dest_b2b", "yes" if rd == prev_dest else "no")
            prev_dest = rd

        if wen and waddr != 0:
            regs[waddr] = wdata
            last_write[waddr] = idx


def main():
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("dirs", nargs="*", help="rpg_out directories")
    p.add_argument("--prog", action="append", default=[])
    p.add_argument("--trace", action="append", default=[])
    a = p.parse_args()

    pairs = list(zip(a.prog, a.trace))
    for d in a.dirs:
        for t in sorted(glob.glob(os.path.join(d, "trace_s*_suite*.txt"))):
            seed = re.search(r"trace_s(\d+)_suite", t).group(1)
            pairs.append((os.path.join(d, f"prog_s{seed}.txt"), t))
    if not pairs:
        sys.exit("no program/trace pairs found")

    cov = make_cov()
    for prog, trace in pairs:
        replay(cov, load_prog(prog), trace)
    print(f"runs: {len(pairs)}")
    cov.report()


if __name__ == "__main__":
    main()
