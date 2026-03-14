SWIFT_FLAGS = -framework IOKit -framework AudioToolbox -framework CoreAudio -framework CoreMIDI -framework CoreFoundation

.PHONY: build run clean list-keyboards list-speakers

build: piano

piano: piano.swift
	swiftc -o piano piano.swift $(SWIFT_FLAGS)

run: piano
	sudo ./piano

list-keyboards: piano
	./piano --list-keyboards

list-speakers: piano
	./piano --list-speakers

clean:
	rm -f piano
