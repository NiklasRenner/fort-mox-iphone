# The app's database code on a computer: `make -C tools`, on Linux or a Mac (needs sqlite3, zlib, OpenSSL, Frameworks/simdjson from
# scripts/get-libraries.sh or SIMDJSON=<folder>, and Frameworks/git-<system> from scripts/get-git.sh or GIT=<folder>).
SIMDJSON ?= ../Frameworks/simdjson
GIT ?= ../Frameworks/git-$(if $(filter Darwin,$(shell uname)),macosx,linux)
OUT ?= ../build/tools
CXX = c++
CXXFLAGS = -O2 -std=c++20 -Wall -I../Core -I$(SIMDJSON) -I$(GIT)/include
SHARED = $(addprefix $(OUT)/,database.o names.o simdjson.o)
vpath %.cpp . ../Core/catalog ../Core/cards ../Core/git $(SIMDJSON)

all: $(OUT)/bridge $(OUT)/build_catalog
$(OUT)/bridge: $(addprefix $(OUT)/,bridge.o screens.o backup.o sha256.o remote.o) $(SHARED)
	$(CXX) -o $@ $^ -L$(GIT)/lib -lgit2 -lssh2 -lcrypto -lsqlite3 -lz
$(OUT)/build_catalog: $(addprefix $(OUT)/,build_catalog.o catalog.o card_row.o files.o) $(SHARED)
	$(CXX) -o $@ $^ -lsqlite3 -lz
$(OUT)/%.o: %.cpp $(wildcard ../Core/*/*.h)
	@mkdir -p $(OUT)
	$(CXX) $(CXXFLAGS) -c -o $@ $<
.SECONDARY:
