// SPDX-License-Identifier: MIT
pragma solidity >=0.8.19;

import "@openzeppelin/contracts@5.4.0/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts@5.4.0/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts@5.4.0/token/ERC721/extensions/ERC721URIStorage.sol";
import "@openzeppelin/contracts@5.4.0/access/Ownable.sol";
import "@openzeppelin/contracts@5.4.0/utils/Strings.sol";

contract CashCardNFTV2 is ERC721, ERC721URIStorage, Ownable {
    uint256 private _tokenIdCounter;

    // Structure pour chaque CashCard NFT
    struct CashCard {
        uint256 totalDeposited;    // Total déposé (en wei pour ETH, en unités token pour ERC20)
        uint256 cashbackBalance;   // Solde cashback disponible (85% du total)
        uint256 lastDepositTime;   // Timestamp du dernier dépôt
        string tier;              // Niveau: "Bronze", "Silver", "Gold", "Diamond"
        bool isActive;            // Statut actif/inactif
        address tokenAddress;     // Adresse du token utilisé (0x0 pour ETH)
    }

    // Structure pour les tokens acceptés
    struct AcceptedToken {
        bool isAccepted;
        uint8 decimals;
        string symbol;
    }

    // Mapping tokenId => CashCard data
    mapping(uint256 => CashCard) public cashCards;

    // Mapping user address => tokenId (un NFT par utilisateur)
    mapping(address => uint256) public userToTokenId;

    // Mapping user => has NFT
    mapping(address => bool) public hasNFT;

    // Mapping des tokens acceptés (0x0 = ETH natif)
    mapping(address => AcceptedToken) public acceptedTokens;

    // Events
    event CashCardMinted(address indexed user, uint256 indexed tokenId, uint256 amount, address indexed tokenAddress);
    event CashCardRecharged(address indexed user, uint256 indexed tokenId, uint256 amount, address indexed tokenAddress);
    event CashbackUsed(address indexed user, uint256 indexed tokenId, uint256 amount);
    event TokenAdded(address indexed tokenAddress, string symbol, uint8 decimals);
    event TokenRemoved(address indexed tokenAddress);

    // Seuils pour les tiers en USD (approximatif)
    // Ces valeurs seront ajustées selon le token
    uint256 public constant BRONZE_THRESHOLD_USD = 100;   // ~100$
    uint256 public constant SILVER_THRESHOLD_USD = 500;   // ~500$
    uint256 public constant GOLD_THRESHOLD_USD = 1000;    // ~1000$
    uint256 public constant DIAMOND_THRESHOLD_USD = 5000; // ~5000$

    // Pourcentage de cashback (85%)
    uint256 public constant CASHBACK_PERCENTAGE = 85;

    constructor() ERC721("CashCard", "CASH") Ownable(msg.sender) {
        // Ajouter ETH natif par défaut
        acceptedTokens[address(0)] = AcceptedToken({
            isAccepted: true,
            decimals: 18,
            symbol: "ETH"
        });
    }

    /**
     * @dev Ajouter un token accepté (owner only)
     */
    function addAcceptedToken(
        address tokenAddress,
        uint8 decimals,
        string memory symbol
    ) external onlyOwner {
        require(tokenAddress != address(0), "Use address(0) for ETH");
        require(!acceptedTokens[tokenAddress].isAccepted, "Token already accepted");

        acceptedTokens[tokenAddress] = AcceptedToken({
            isAccepted: true,
            decimals: decimals,
            symbol: symbol
        });

        emit TokenAdded(tokenAddress, symbol, decimals);
    }

    /**
     * @dev Supprimer un token accepté (owner only)
     */
    function removeAcceptedToken(address tokenAddress) external onlyOwner {
        require(tokenAddress != address(0), "Cannot remove ETH");
        require(acceptedTokens[tokenAddress].isAccepted, "Token not accepted");

        delete acceptedTokens[tokenAddress];
        emit TokenRemoved(tokenAddress);
    }

    /**
     * @dev Vérifier si un token est accepté
     */
    function isTokenAccepted(address tokenAddress) public view returns (bool) {
        return acceptedTokens[tokenAddress].isAccepted;
    }

    /**
     * @dev Mint un nouveau CashCard NFT ou recharge celui existant avec ETH
     */
    function mintOrRechargeETH() public payable {
        require(msg.value > 0, "Must send ETH to mint/recharge");
        require(isTokenAccepted(address(0)), "ETH not accepted");

        if (hasNFT[msg.sender]) {
            _rechargeCashCard(msg.sender, msg.value, address(0));
        } else {
            _mintNewCashCard(msg.sender, msg.value, address(0));
        }
    }

    /**
     * @dev Mint un nouveau CashCard NFT ou recharge celui existant avec un token ERC20
     */
    function mintOrRechargeToken(address tokenAddress, uint256 amount) public {
        require(amount > 0, "Amount must be greater than 0");
        require(isTokenAccepted(tokenAddress), "Token not accepted");
        require(tokenAddress != address(0), "Use mintOrRechargeETH for ETH");

        // Transférer les tokens depuis l'utilisateur
        IERC20 token = IERC20(tokenAddress);
        require(
            token.transferFrom(msg.sender, address(this), amount),
            "Token transfer failed"
        );

        if (hasNFT[msg.sender]) {
            _rechargeCashCard(msg.sender, amount, tokenAddress);
        } else {
            _mintNewCashCard(msg.sender, amount, tokenAddress);
        }
    }

    /**
     * @dev Mint un nouveau CashCard NFT
     */
    function _mintNewCashCard(address user, uint256 amount, address tokenAddress) private {
        uint256 tokenId = _tokenIdCounter;
        _tokenIdCounter++;

        // Calcul du cashback (85%)
        uint256 cashbackAmount = (amount * CASHBACK_PERCENTAGE) / 100;

        // Transfert immédiat de 85% au owner pour conversion EUR et crédit carte bancaire
        if (tokenAddress == address(0)) {
            // ETH natif
            (bool success,) = payable(owner()).call{value: cashbackAmount}("");
            require(success, "ETH cashback transfer failed");
        } else {
            // Token ERC20
            IERC20 token = IERC20(tokenAddress);
            require(
                token.transfer(owner(), cashbackAmount),
                "Token cashback transfer failed"
            );
        }

        // Détermination du tier (simplifié - basé sur la valeur en tokens)
        string memory tier = _getTier(amount, tokenAddress);

        // Création du CashCard (cashbackBalance = 0 car déjà transféré)
        cashCards[tokenId] = CashCard({
            totalDeposited: amount,
            cashbackBalance: 0, // Cashback déjà transféré au owner
            lastDepositTime: block.timestamp,
            tier: tier,
            isActive: true,
            tokenAddress: tokenAddress
        });

        // Mapping user <=> tokenId
        userToTokenId[user] = tokenId;
        hasNFT[user] = true;

        // Mint du NFT
        _safeMint(user, tokenId);

        // Set metadata URI (sera généré côté backend)
        string memory newTokenURI = _generateTokenURI(tokenId);
        _setTokenURI(tokenId, newTokenURI);

        emit CashCardMinted(user, tokenId, amount, tokenAddress);
    }

    /**
     * @dev Recharge un CashCard existant
     */
    function _rechargeCashCard(address user, uint256 amount, address tokenAddress) private {
        uint256 tokenId = userToTokenId[user];
        CashCard storage card = cashCards[tokenId];

        // Vérifier que le token utilisé est compatible (pour simplifier, on accepte tous les tokens acceptés)
        require(isTokenAccepted(tokenAddress), "Token not accepted for recharge");

        // Calcul du nouveau cashback
        uint256 newCashback = (amount * CASHBACK_PERCENTAGE) / 100;

        // Transfert immédiat de 85% au owner pour conversion EUR et crédit carte bancaire
        if (tokenAddress == address(0)) {
            // ETH natif
            (bool success,) = payable(owner()).call{value: newCashback}("");
            require(success, "ETH cashback transfer failed");
        } else {
            // Token ERC20
            IERC20 token = IERC20(tokenAddress);
            require(
                token.transfer(owner(), newCashback),
                "Token cashback transfer failed"
            );
        }

        // Mise à jour des données (cashbackBalance reste à 0)
        // Note: On pourrait mixer les tokens, mais pour simplifier on garde le dernier
        card.totalDeposited += amount;
        card.lastDepositTime = block.timestamp;
        card.tier = _getTier(card.totalDeposited, card.tokenAddress);
        card.tokenAddress = tokenAddress; // Mise à jour vers le dernier token utilisé

        // Mise à jour des métadonnées
        string memory newTokenURI = _generateTokenURI(tokenId);
        _setTokenURI(tokenId, newTokenURI);

        emit CashCardRecharged(user, tokenId, amount, tokenAddress);
    }

    /**
     * @dev Utilisation du cashback (appelé par le backend via owner)
     */
    function useCashback(address user, uint256 amount) public onlyOwner {
        require(hasNFT[user], "User has no NFT");

        uint256 tokenId = userToTokenId[user];
        CashCard storage card = cashCards[tokenId];

        require(card.cashbackBalance >= amount, "Insufficient cashback balance");
        require(card.isActive, "Card is not active");

        card.cashbackBalance -= amount;

        emit CashbackUsed(user, tokenId, amount);
    }

    /**
     * @dev Détermine le tier basé sur le montant total déposé
     * Note: Version simplifiée - dans la vraie vie il faudrait un oracle de prix
     */
    function _getTier(uint256 totalAmount, address tokenAddress) private view returns (string memory) {
        AcceptedToken memory tokenInfo = acceptedTokens[tokenAddress];

        // Conversion simplifiée - on suppose 1 token = 1$ pour les stablecoins
        // Pour ETH, on suppose 1 ETH = 2500$ (à ajuster avec un oracle)
        uint256 valueInUSD;

        if (tokenAddress == address(0)) {
            // ETH: 1 ETH = 2500 USD (approximation)
            valueInUSD = (totalAmount * 2500) / (10 ** tokenInfo.decimals);
        } else {
            // Stablecoins: 1 token = 1 USD
            valueInUSD = totalAmount / (10 ** tokenInfo.decimals);
        }

        if (valueInUSD >= DIAMOND_THRESHOLD_USD) return "Diamond";
        if (valueInUSD >= GOLD_THRESHOLD_USD) return "Gold";
        if (valueInUSD >= SILVER_THRESHOLD_USD) return "Silver";
        return "Bronze";
    }

    /**
     * @dev Génère l'URI des métadonnées (pointera vers votre API)
     */
    function _generateTokenURI(uint256 tokenId) private pure returns (string memory) {
        return string(abi.encodePacked("https://yourdomain.com/api/nft/metadata/", Strings.toString(tokenId)));
    }

    /**
     * @dev Récupère les données d'un CashCard
     */
    function getCashCard(uint256 tokenId) public view returns (CashCard memory) {
        return cashCards[tokenId];
    }

    /**
     * @dev Récupère le CashCard d'un utilisateur
     */
    function getUserCashCard(address user) public view returns (CashCard memory, uint256) {
        require(hasNFT[user], "User has no NFT");
        uint256 tokenId = userToTokenId[user];
        return (cashCards[tokenId], tokenId);
    }

    /**
     * @dev Retrait des fonds ETH restants (owner only)
     */
    function withdrawETH() public onlyOwner {
        uint256 balance = address(this).balance;
        require(balance > 0, "No ETH to withdraw");

        (bool success,) = payable(owner()).call{value: balance}("");
        require(success, "ETH withdrawal failed");
    }

    /**
     * @dev Retrait des tokens ERC20 restants (owner only)
     */
    function withdrawToken(address tokenAddress, uint256 amount) public onlyOwner {
        require(tokenAddress != address(0), "Use withdrawETH for ETH");

        IERC20 token = IERC20(tokenAddress);
        require(
            token.transfer(owner(), amount),
            "Token withdrawal failed"
        );
    }

    /**
     * @dev Désactive/réactive une carte (owner only)
     */
    function setCardStatus(uint256 tokenId, bool status) public onlyOwner {
        cashCards[tokenId].isActive = status;
    }

    function tokenURI(uint256 tokenId)
    public
    view
    override(ERC721, ERC721URIStorage)
    returns (string memory)
    {
        return super.tokenURI(tokenId);
    }

    function supportsInterface(bytes4 interfaceId)
    public
    view
    override(ERC721, ERC721URIStorage)
    returns (bool)
    {
        return super.supportsInterface(interfaceId);
    }
}