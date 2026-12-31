# SPDX-License-Identifier: GPL-3.0-or-later
# ARCH=native builds for the card in this computer.
NVCC ?= nvcc
ARCH ?= native

freevain: freevain.cu
	$(NVCC) -O3 -arch=$(ARCH) $< -o $@

test_freevain: test_freevain.cpp
	$(CXX) -std=c++17 -O1 -Wall $< -o $@

test: freevain test_freevain
	./test_freevain

clean:
	rm -f freevain test_freevain

.PHONY: test clean
