.PHONY: test app install-app firmware clean

test:
	npm test

app:
	./macos/build.sh

install-app:
	node scripts/install-app.mjs

firmware:
	arduino-cli compile --fqbn "esp32:esp32:esp32c3:CDCOnBoot=cdc,PartitionScheme=huge_app" firmware/esp32/agentring_ring

clean:
	rm -rf dist macos/.build
