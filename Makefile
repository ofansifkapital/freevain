# SPDX-License-Identifier: GPL-3.0-or-later
# ARCH=native builds for the card in this computer.
NVCC ?= nvcc
ARCH ?= native

all: freevain-gpu .venv

freevain-gpu: freevain.cu
	$(NVCC) -O3 -arch=$(ARCH) $< -o $@

.venv: requirements.txt
	python3 -m venv $@
	$@/bin/pip install -q -r $<
	touch $@

test: all
	.venv/bin/python test_freevain.py

clean:
	rm -rf freevain-gpu .venv

.PHONY: all test clean
