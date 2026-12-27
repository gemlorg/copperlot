.PHONY: build test snapshot snapshot-check coverage slither abi anvil-deploy

# Fuzz and invariant runs don't have a stable gas cost
SNAPSHOT_FLAGS := --no-match-test "testFuzz|invariant_"

build:
	forge build

test:
	forge test

snapshot:
	forge snapshot $(SNAPSHOT_FLAGS)

snapshot-check:
	forge snapshot --check $(SNAPSHOT_FLAGS)

coverage:
	forge coverage --ir-minimum --no-match-coverage "(test|script|deprecated)/"

slither:
	slither .

abi: build
	npm run abi -w sdk

# Needs a running anvil, uses its first account. WETH only has to be a contract, so take any mock.
anvil-deploy:
	@test -n "$(WETH)" || (echo "usage: make anvil-deploy WETH=0x..." && exit 1)
	OWNER=0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266 \
	FEE_RECIPIENT=0x70997970C51812dc3A010C7d01b50e0d17dc79C8 \
	forge script script/Deploy.s.sol --rpc-url http://127.0.0.1:8545 --broadcast \
		--private-key 0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80
