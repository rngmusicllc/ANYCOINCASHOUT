// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/ERC20Burnable.sol";
import "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

// Interface for a generic price oracle
interface IPriceOracle {
    function getPrice(address token) external view returns (uint256);
}

// Minimal Wrapped ERC20 implementation
contract WrappedToken is ERC20Burnable, Ownable {
    address public originalToken;

    constructor(
        string memory name_,
        string memory symbol_,
        address initialHolder,
        address originalTokenAddress,
        uint256 initialSupply
    ) ERC20(name_, symbol_) {
        originalToken = originalTokenAddress;
        _mint(initialHolder, initialSupply);
        transferOwnership(initialHolder);
    }
}

contract WrappedTokenFactory is Ownable {
    struct WrappedInfo {
        address originalToken;
        address wrappedToken;
    }

    mapping(address => WrappedInfo) public userWrappedTokens;
    address[] public supportedStablecoins;
    mapping(address => bool) public isSupportedStablecoin;
    IPriceOracle public priceOracle;

    // Mapping to store liquidity pools
    mapping(address => mapping(address => uint256)) public liquidityPools;
    mapping(address => address) public tokenToLiquidityPoolToken;

    event Wrapped(address indexed user, address original, address wrapped);
    event Swapped(address indexed user, uint256 wrappedAmount, uint256 stablecoinAmount);
    event LiquidityAdded(address indexed user, address token, uint256 amount);
    event LiquidityRemoved(address indexed user, address token, uint256 amount);

    constructor(address _priceOracleAddress) {
        priceOracle = IPriceOracle(_priceOracleAddress);
    }

    // Set the price oracle address
    function setPriceOracle(address _priceOracleAddress) external onlyOwner {
        priceOracle = IPriceOracle(_priceOracleAddress);
    }

    // Add new stablecoins to be supported
    function addSupportedStablecoin(address _stablecoin) external onlyOwner {
        require(!isSupportedStablecoin[_stablecoin], "Stablecoin already supported");
        supportedStablecoins.push(_stablecoin);
        isSupportedStablecoin[_stablecoin] = true;
    }

    function wrapTokens(address _token, uint256 _amount) external {
        // Prevent re-wrapping of the same token for simplicity.
        // In a more complex dApp, you might handle this differently.
        require(userWrappedTokens[msg.sender].wrappedToken == address(0), "User already has a wrapped token.");

        // Pull the tokens from the user's wallet
        IERC20(_token).transferFrom(msg.sender, address(this), _amount);

        // Get token metadata and create a new wrapped token
        string memory name_ = string(abi.encodePacked("Wrapped ", IERC20Metadata(_token).name()));
        string memory symbol_ = string(abi.encodePacked("W", IERC20Metadata(_token).symbol()));

        // Deploy a new WrappedToken contract for the user
        WrappedToken newWrappedToken = new WrappedToken(name_, symbol_, msg.sender, _token, _amount);

        // Record the new wrapped token in the factory
        userWrappedTokens[msg.sender] = WrappedInfo(_token, address(newWrappedToken));

        emit Wrapped(msg.sender, _token, address(newWrappedToken));
    }

    function getSwapAmount(address _wrappedToken, address _stablecoin, uint256 _wrappedAmount) public view returns (uint256) {
        require(isSupportedStablecoin[_stablecoin], "Stablecoin not supported.");
        WrappedInfo memory info = userWrappedTokens[msg.sender];
        require(info.wrappedToken == _wrappedToken, "Wrapped token does not belong to user.");

        uint256 wrappedTokenPrice = priceOracle.getPrice(info.originalToken);
        uint256 stablecoinPrice = priceOracle.getPrice(_stablecoin);

        require(wrappedTokenPrice > 0 && stablecoinPrice > 0, "Invalid price data.");

        // Calculate swap amount based on the value of the original token
        return (_wrappedAmount * wrappedTokenPrice) / stablecoinPrice;
    }

    function swapForStablecoin(address _wrappedToken, address _stablecoin, uint256 _wrappedAmount) external {
        require(isSupportedStablecoin[_stablecoin], "Stablecoin not supported.");
        WrappedInfo memory info = userWrappedTokens[msg.sender];
        require(info.wrappedToken == _wrappedToken, "Wrapped token does not belong to user.");
        require(IERC20(_wrappedToken).balanceOf(msg.sender) >= _wrappedAmount, "Insufficient wrapped token balance.");

        // Burn the user's wrapped tokens
        IERC20(_wrappedToken).transferFrom(msg.sender, address(this), _wrappedAmount);
        ERC20Burnable(info.wrappedToken).burn(_wrappedAmount);

        // Calculate the amount of stablecoin to send
        uint256 stablecoinAmount = getSwapAmount(_wrappedToken, _stablecoin, _wrappedAmount);

        // Transfer stablecoin to the user
        // This assumes the factory has enough stablecoin liquidity.
        // In a real-world scenario, this would interact with a DEX.
        IERC20(_stablecoin).transfer(msg.sender, stablecoinAmount);

        emit Swapped(msg.sender, _wrappedAmount, stablecoinAmount);
    }
    
    // Function to add liquidity. This is a simplified model.
    function addLiquidity(address _token, uint256 _amount) external {
        require(isSupportedStablecoin[_token], "Can only add liquidity with stablecoin.");
        IERC20(_token).transferFrom(msg.sender, address(this), _amount);
        liquidityPools[_token][msg.sender] += _amount;
        emit LiquidityAdded(msg.sender, _token, _amount);
    }

    // Function to remove liquidity
    function removeLiquidity(address _token, uint256 _amount) external {
        require(isSupportedStablecoin[_token], "Can only remove liquidity with stablecoin.");
        require(liquidityPools[_token][msg.sender] >= _amount, "Insufficient liquidity.");
        liquidityPools[_token][msg.sender] -= _amount;
        IERC20(_token).transfer(msg.sender, _amount);
        emit LiquidityRemoved(msg.sender, _token, _amount);
    }
}