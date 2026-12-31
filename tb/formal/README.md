# Formal Verification (`SymbiYosys`)

This directory contains SymbiYosys (`.sby`) formal verification harnesses for `ahb5_pio`.

## Tasks
- **`bmc`**: Bounded Model Checking (depth 20) - finds counterexamples to AHB5 protocol assertions.
- **`prove`**: k-Induction proof - mathematically proves protocol invariants for all cycles.
- **`cover`**: Reachability checks for key FSM states (e.g., 2-cycle ERROR response, wait states).

## Running
```bash
# Locally (requires sby, yosys, yosys-slang, z3)
make formal

# Inside the minimal Docker dev container
make ENV=docker formal
```

Counterexample waveforms (if any assertion fails) are written to `build/formal/` as `.vcd` files.
