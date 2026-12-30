#!/usr/bin/env python3
"""Bounded ARM64 disassembly aid for selected Objective-C method implementations.

Function boundaries are taken from Mach-O LC_FUNCTION_STARTS metadata when
available, with an instruction cap as a fallback. This is not a complete
control-flow disassembler or symbolic executor: indirect dispatch, data-flow,
ownership, thread affinity, and safe hook contracts require separate evidence.
"""
