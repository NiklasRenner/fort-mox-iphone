# The app's database code on a computer: `make -C tools`, on Linux or a Mac (needs sqlite3, zlib and Frameworks/simdjson from
# scripts/get-libraries.sh, or SIMDJSON=<folder>).
SIMDJSON ?= ../Frameworks/simdjson
OUT ?= ../build/tools
CXX = c++
CXXFLAGS = -O2 -std=c++20 -Wall -I../Core -I$(SIMDJSON)
SHARED = $(addprefix $(OUT)/,database.o names.o simdjson.o)
vpath %.cpp . ../Core/catalog ../Core/cards $(SIMDJSON)

all: $(OUT)/bridge $(OUT)/build_catalog
$(OUT)/bridge: $(addprefix $(OUT)/,bridge.o screens.o backup.o) $(SHARED)
	$(CXX) -o $@ $^ -lsqlite3 -lz
$(OUT)/build_catalog: $(addprefix $(OUT)/,build_catalog.o catalog.o card_row.o files.o) $(SHARED)
	$(CXX) -o $@ $^ -lsqlite3 -lz
$(OUT)/%.o: %.cpp $(wildcard ../Core/*/*.h)
	@mkdir -p $(OUT)
	$(CXX) $(CXXFLAGS) -c -o $@ $<
.SECONDARY:
