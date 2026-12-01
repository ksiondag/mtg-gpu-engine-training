"""Compile CUDA source to native GPU code, cache it, and launch its kernels.

``KernelModule(source)`` is the entry point. A cold compile runs in a child
process with a memory limit; the CUBIN is cached by source and toolchain, so
an unchanged source loads in well under a second.
"""
