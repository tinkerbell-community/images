# Build Configuration - extracted from Pkgfile
PKGS_VERSION ?= $(shell yq '.pkgs_version' Pkgfile)
TALOS_VERSION ?= $(shell yq '.talos_version' Pkgfile)

REGISTRY ?= ghcr.io
REGISTRY_USERNAME ?= tinkerbell-community

TAG ?= $(shell git describe --tags --exact-match)

# Kernel build configuration
PLATFORM ?= linux/arm64
PROGRESS ?= auto
PUSH ?= true
CI_ARGS ?=

EXTENSIONS ?= ghcr.io/siderolabs/gvisor:20250505.0@sha256:d7503b59603f030b972ceb29e5e86979e6c889be1596e87642291fee48ce380c

PKG_REPOSITORY = https://github.com/siderolabs/pkgs.git
TALOS_REPOSITORY = https://github.com/siderolabs/talos.git

VENDOR_DIRECTORY := $(PWD)/vendor
PATCHES_DIRECTORY := $(PWD)/patches

.PHONY: help clean list-profiles build arm64 amd64
.PHONY: vendor vendor-clean patches-pkgs patches-talos patches
.PHONY: kernel installer
.PHONY: release release-kernel release-installer
.PHONY: download-push-talos

#
# Help
#
help:
	@echo "Talos Images Build Framework"
	@echo ""
	@echo "=== Machine-image Builds ==="
	@echo "  arm64          - Build generic ARM64 image"
	@echo "  amd64          - Build generic AMD64 image"
	@echo ""
	@echo "=== Advanced Build Targets ==="
	@echo "  vendor         - Clone repositories required for the build"
	@echo "  patches        - Apply kernel config patch"
	@echo "  kernel         - Build kernel"
	@echo "  installer      - Build installer docker image and disk image"
	@echo "  release        - Tag images with current Git tag (for final release)"
	@echo ""
	@echo "=== Maintenance ==="
	@echo "  clean          - Remove build artifacts and vendor"
	@echo ""
	@echo "Examples:"
	@echo "  make arm64"
	@echo "  make vendor patches kernel installer"

#
# Checkouts
#
vendor:
	@mkdir -p "$(VENDOR_DIRECTORY)"

$(VENDOR_DIRECTORY)/pkgs:
	git clone -c advice.detachedHead=false --branch "$(PKGS_VERSION)" "$(PKG_REPOSITORY)" "$(VENDOR_DIRECTORY)/pkgs"

$(VENDOR_DIRECTORY)/talos:
	git clone -c advice.detachedHead=false --branch "$(TALOS_VERSION)" "$(TALOS_REPOSITORY)" "$(VENDOR_DIRECTORY)/talos"

vendor-clean:
	rm -rf "$(VENDOR_DIRECTORY)/pkgs"
	rm -rf "$(VENDOR_DIRECTORY)/talos"

.PHONY: vendor-all
vendor-all: vendor $(VENDOR_DIRECTORY)/pkgs $(VENDOR_DIRECTORY)/talos

#
# Patches
#
patches-pkgs: $(VENDOR_DIRECTORY)/pkgs
	@echo "Patching kernel config: CONFIG_BCM2712_MIP=m -> CONFIG_BCM2712_MIP=y"
	sed -i 's/CONFIG_BCM2712_MIP=m/CONFIG_BCM2712_MIP=y/' $(VENDOR_DIRECTORY)/pkgs/kernel/build/config-arm64

patches-talos: $(VENDOR_DIRECTORY)/talos
	@echo "Removing irq-bcm2712-mip.ko from modules list (CONFIG_BCM2712_MIP is now built-in, not a module)"
	sed -i '/kernel\/drivers\/irqchip\/irq-bcm2712-mip\.ko/d' $(VENDOR_DIRECTORY)/talos/hack/modules-arm64.txt

patches: patches-pkgs patches-talos

PKGS_TAG = $(shell cd $(VENDOR_DIRECTORY)/pkgs && git describe --tag --always --dirty --match v[0-9]\*)

#
# Kernel
#
kernel: patches-pkgs
	cd "$(VENDOR_DIRECTORY)/pkgs" && \
		$(MAKE) \
			REGISTRY=$(REGISTRY) USERNAME=$(REGISTRY_USERNAME) PUSH=$(PUSH) \
			PLATFORM=$(PLATFORM) \
			PROGRESS=$(PROGRESS) \
			CI_ARGS="$(CI_ARGS)" \
			kernel

TALOS_TAG = $(shell cd $(VENDOR_DIRECTORY)/talos && git describe --tag --always --dirty --match v[0-9]\*)

#
# Installer/Image
#
installer: $(VENDOR_DIRECTORY)/talos patches-talos
	cd "$(VENDOR_DIRECTORY)/talos" && \
		$(MAKE) \
			REGISTRY=$(REGISTRY) USERNAME=$(REGISTRY_USERNAME) PUSH=$(PUSH) \
			PKG_KERNEL=$(REGISTRY)/$(REGISTRY_USERNAME)/kernel:$(PKGS_VERSION) \
			INSTALLER_ARCH=arm64 PLATFORM=$(PLATFORM) \
			PROGRESS=$(PROGRESS) \
			CI_ARGS="$(CI_ARGS)" \
			IMAGER_ARGS="--base-installer-image=$(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:$(TALOS_TAG) --system-extension-image=$(EXTENSIONS)" \
			kernel initramfs imager installer-base installer

#
# Release
#
release-kernel:
	docker pull $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:$(PKGS_TAG) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:$(PKGS_TAG) $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:$(PKGS_VERSION) && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:$(PKGS_VERSION) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:$(PKGS_VERSION) $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:latest && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/kernel:latest

release-installer:
	docker pull $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:$(TALOS_TAG) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:$(TALOS_TAG) $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:$(TALOS_VERSION) && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:$(TALOS_VERSION) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:$(TALOS_VERSION) $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:latest && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/installer-base:latest && \
		docker pull $(REGISTRY)/$(REGISTRY_USERNAME)/installer:$(TALOS_TAG) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/installer:$(TALOS_TAG) $(REGISTRY)/$(REGISTRY_USERNAME)/installer:$(TALOS_VERSION) && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/installer:$(TALOS_VERSION) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/installer:$(TALOS_VERSION) $(REGISTRY)/$(REGISTRY_USERNAME)/installer:latest && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/installer:latest && \
		docker pull $(REGISTRY)/$(REGISTRY_USERNAME)/imager:$(TALOS_TAG) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/imager:$(TALOS_TAG) $(REGISTRY)/$(REGISTRY_USERNAME)/imager:$(TALOS_VERSION) && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/imager:$(TALOS_VERSION) && \
		docker tag $(REGISTRY)/$(REGISTRY_USERNAME)/imager:$(TALOS_VERSION) $(REGISTRY)/$(REGISTRY_USERNAME)/imager:latest && \
		docker push $(REGISTRY)/$(REGISTRY_USERNAME)/imager:latest

release: release-kernel release-installer

#
# Machine Images
#

arm64:
	./scripts/build.sh \
		--arch arm64 \
		--platform nocloud \
		--version $(TALOS_VERSION) \
		--imager $(REGISTRY)/$(REGISTRY_USERNAME)/imager \
		--base-installer $(REGISTRY)/$(REGISTRY_USERNAME)/installer:$(TALOS_VERSION) \
		--extension ghcr.io/siderolabs/iscsi-tools:v0.2.0 \
		--extension ghcr.io/siderolabs/util-linux-tools:2.41.2 \
		--kernel-arg console=tty0 \
		--kernel-arg console=ttyAMA10,115200 \
		--kernel-arg talos.dashboard.console=ttyAMA10 \
		--disk-size 1306902528

amd64:
	./scripts/build.sh \
		--arch amd64 \
		--platform nocloud \
		--version $(TALOS_VERSION) \
		--imager ghcr.io/siderolabs/imager \
		--base-installer ghcr.io/siderolabs/installer-base:$(TALOS_VERSION) \
		--extension ghcr.io/siderolabs/iscsi-tools:v0.2.0 \
		--extension ghcr.io/siderolabs/util-linux-tools:2.41.2 \
		--extension ghcr.io/siderolabs/intel-ucode:20251111 \
		--extension ghcr.io/siderolabs/nvme-cli:v2.14 \
		--extension ghcr.io/siderolabs/amd-ucode:20260110 \
		--extension ghcr.io/siderolabs/nvidia-open-gpu-kernel-modules-production:595.71.05-$(TALOS_VERSION) \
		--extension ghcr.io/siderolabs/nvidia-container-toolkit-production:595.71.05-v1.19.0

#
# Clean
#
clean: vendor-clean
	rm -rf _out/
	@echo "Build artifacts removed"

