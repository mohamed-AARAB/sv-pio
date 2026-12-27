=======================================
RP2350 PIO v1 Instruction Set Reference
=======================================

Each of the four state machines executes a deterministic 16-bit instruction set fetched from the shared 32-word instruction memory (``IMEM``). Every non-stalled instruction executes in **1 state-machine clock cycle** (as paced by ``SMx_CLKDIV``), optionally followed by up to 31 delay cycles.

16-Bit Instruction Encoding
---------------------------

.. list-table:: PIO Instruction Bit Layout
   :widths: 15 20 65
   :header-rows: 1

   * - Bit Field
     - Name
     - Description
   * - ``[15:13]``
     - ``Opcode``
     - Selects one of the 9 PIO instructions (``JMP``, ``WAIT``, ``IN``, ``OUT``, ``PUSH``/``PULL``, ``MOV``, ``IRQ``, ``SET``).
   * - ``[12:8]``
     - ``Delay / Side-set``
     - 5-bit field dynamically partitioned by ``PINCTRL.SIDESET_COUNT`` and ``EXECCTRL.SIDE_EN``. Side-set bits occupy the MSBs; remaining LSBs encode 0–31 post-execution delay cycles.
   * - ``[7:5]``
     - ``Arg1``
     - Instruction-specific operand (condition, polarity/source, source/destination, or ``PUSH``/``PULL`` direction & flags).
   * - ``[4:0]``
     - ``Arg2``
     - 5-bit immediate, jump target address, bit count (``0`` = 32), IRQ index, or ``MOV`` source/operation.

Instruction Summary & Cycle-Exact Rules
---------------------------------------

.. list-table:: PIO v1 Instruction Set
   :widths: 12 12 28 48
   :header-rows: 1

   * - Opcode
     - Mnemonic
     - Syntax / Fields
     - Cycle-Exact Execution Semantics
   * - ``3'b000``
     - ``JMP``
     - ``JMP cond, addr[4:0]``
     - Branches to ``addr`` if ``cond`` is true (Always, ``!X``, ``X--``, ``!Y``, ``Y--``, ``X!=Y``, ``PIN``, ``!OSRE``). **Pre-decrement rule:** ``X--`` and ``Y--`` test for non-zero *before* decrementing, and always decrement regardless of branch outcome.
   * - ``3'b001``
     - ``WAIT``
     - ``WAIT pol, src, idx[4:0]``
     - Stalls until condition matches polarity ``pol`` (0 or 1). Sources: ``GPIO`` (absolute), ``PIN`` (relative to ``IN_BASE``), ``IRQ`` (wait for flag; **auto-clears** the flag when ``pol=1`` and condition is met), or ``JMPPIN`` (RP2350 v1).
   * - ``3'b010``
     - ``IN``
     - ``IN src, bit_count[4:0]``
     - Shifts ``bit_count`` (``1..32``, ``0`` = 32) bits from ``src`` (``PINS``, ``X``, ``Y``, ``NULL``, ``ISR``, ``OSR``) into ``ISR`` according to ``SHIFTCTRL.IN_SHIFTDIR``, incrementing the input shift counter (saturating at 32). Triggers **autopush** if enabled and threshold is reached.
   * - ``3'b011``
     - ``OUT``
     - ``OUT dst, bit_count[4:0]``
     - Shifts ``bit_count`` (``1..32``, ``0`` = 32) bits out of ``OSR`` into ``dst`` (``PINS``, ``X``, ``Y``, ``NULL``, ``PINDIRS``, ``PC``, ``ISR``, ``EXEC``) according to ``SHIFTCTRL.OUT_SHIFTDIR``. Triggers **autopull** if enabled and threshold is reached. ``OUT EXEC`` executes the shifted 16-bit value on the next cycle.
   * - ``3'b100`` (``[7]=0``)
     - ``PUSH``
     - ``PUSH [IfFull] [Block]``
     - Pushes ``ISR`` into RX FIFO and clears ``ISR`` + input shift counter. If ``IfFull=1``, does nothing unless input shift count >= ``PUSH_THRESH``. If FIFO is full: stalls when ``Block=1`` (setting ``FDEBUG.RXSTALL``), or discards when ``Block=0``.
   * - ``3'b100`` (``[7]=1``)
     - ``PULL``
     - ``PULL [IfEmpty] [Block]``
     - Pops TX FIFO into ``OSR`` and clears output shift counter. If ``IfEmpty=1``, does nothing unless output shift count >= ``PULL_THRESH``. If FIFO is empty: stalls when ``Block=1`` (setting ``FDEBUG.TXSTALL``), or copies ``X`` into ``OSR`` when ``Block=0``.
   * - ``3'b101``
     - ``MOV``
     - ``MOV dst, op(src)``
     - Copies ``src`` (``PINS``, ``X``, ``Y``, ``NULL``, ``STATUS``, ``ISR``, ``OSR``) to ``dst`` (``PINS``, ``X``, ``Y``, ``PINDIRS``, ``EXEC``, ``PC``, ``ISR``, ``OSR``) with optional ``op`` (None, Invert ``~``, Bit-reverse ``::``). ``MOV EXEC`` executes the 16-bit result on the next cycle.
   * - ``3'b110``
     - ``IRQ``
     - ``IRQ [Clear] [Wait] idx``
     - Sets or clears an IRQ flag (0–7). If ``Wait=1`` (and ``Clear=0``), stalls until the flag is cleared by another SM or host software. Supports RP2350 ``PREV`` / ``REL`` / ``NEXT`` index modes.
   * - ``3'b111``
     - ``SET``
     - ``SET dst, data[4:0]``
     - Writes 5-bit unsigned immediate ``data`` to ``dst`` (``PINS``, ``X``, ``Y``, ``PINDIRS``). For ``X`` and ``Y``, upper 27 bits are zero-extended.

Key Execution Rules
^^^^^^^^^^^^^^^^^^^

* **Side-set on Stall:** Side-set values are applied on the **first cycle** an instruction is executed, even if the instruction subsequently stalls (e.g., ``WAIT``, blocking ``PUSH``/``PULL``, or ``IRQ WAIT``). Delay cycles only begin counting *after* the instruction completes without stalling.
* **Autopull & Autopush:**
  * *Autopush:* When ``SHIFTCTRL.AUTOPUSH=1`` and ``IN`` causes the input shift counter to reach ``PUSH_THRESH`` (``0`` = 32), ``ISR`` is automatically pushed to the RX FIFO and cleared in the same cycle. If the RX FIFO is full, the SM stalls.
  * *Autopull:* When ``SHIFTCTRL.AUTOPULL=1`` and the output shift counter reaches ``PULL_THRESH`` (``0`` = 32), ``OSR`` is automatically refilled from the TX FIFO. If the TX FIFO is empty on an ``OUT`` instruction, the SM stalls until data arrives.
* **``OUT EXEC`` / ``MOV EXEC``:** Executes the 16-bit instruction word on the *next* SM clock cycle without advancing ``PC`` (unless the executed instruction itself is a ``JMP`` or writes ``PC``).
* **Forced ``SMx_INSTR`` Execution:** Writing a 16-bit opcode to ``SMx_INSTR`` executes it immediately on the next SM clock tick (even if the SM is disabled in ``CTRL.SM_ENABLE``). If the forced instruction stalls, ``EXECCTRL.EXEC_STALLED`` reads ``1`` until it completes or ``CTRL.SM_RESTART`` is asserted.

RP2350 ("PIO Version 1") Additions
----------------------------------

``ahb5_pio`` advertises ``DBG_CFGINFO.VERSION = 1`` and implements the full RP2350 PIO v1 feature set:

* **RX FIFO Random Access (``MOV rxfifo[y|idx], ISR`` / ``MOV OSR, rxfifo[y|idx]``):**
  When ``SHIFTCTRL.FJOIN_RX_PUT`` or ``SHIFTCTRL.FJOIN_RX_GET`` is set, the 4-entry RX FIFO acts as a 4 × 32-bit register file indexed by ``Y[1:0]`` or a 2-bit immediate, also accessible from the host bus via ``RXF_PUTGET[0..15]`` (``0x128``–``0x164``).
* **``WAIT JMPPIN`` (``+0..3``):**
  Extends ``WAIT`` with source ``2'b11`` (``JMPPIN``), waiting on GPIO ``(EXECCTRL.JMP_PIN + idx[1:0]) mod 32``.
* **``MOV PINDIRS, src``:**
  Allows ``MOV`` to target ``PINDIRS`` directly (destination ``3'b011``), enabling dynamic direction switching from ``X``, ``Y``, ``ISR``, ``OSR``, or ``PINS``.
* **``SHIFTCTRL.IN_COUNT`` Masking:**
  Masks ``IN PINS`` and ``MOV dst, PINS`` to the lowest ``IN_COUNT`` bits (``0`` = all 32 bits), zeroing upper bits cleanly without extra shift instructions.
* **``EXECCTRL.STATUS_SEL = IRQ``:**
  Adds mode ``2'b10`` to ``EXECCTRL.STATUS_SEL`` so ``MOV dst, STATUS`` returns ``32'hFFFF_FFFF`` when the IRQ flag selected by ``STATUS_N`` is set, and ``32'h0000_0000`` otherwise.
* **``IRQ PREV / REL / NEXT``:**
  Decodes ``idx[4:3]`` on ``IRQ`` and ``WAIT IRQ`` instructions for relative-to-SM indexing (``REL``) and inter-PIO-block signaling (``PREV`` / ``NEXT``).
