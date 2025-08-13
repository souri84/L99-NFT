// SPDX-License-Identifier: MIT
pragma solidity >=0.8.19;

import "@openzeppelin/contracts@5.4.0/token/ERC721/ERC721.sol";
import "@openzeppelin/contracts@5.4.0/token/ERC721/extensions/ERC721URIStorage.sol";
import "@openzeppelin/contracts@5.4.0/access/Ownable.sol";
import "@openzeppelin/contracts@5.4.0/utils/Strings.sol";

contract CashCardNFT is ERC721, ERC721URIStorage, Ownable {
    uint256 private _tokenIdCounter;
    
    // Structure pour chaque CashCard NFT
    struct CashCard {
        uint256 totalDeposited;    // Total déposé (en wei)
        uint256 cashbackBalance;   // Solde cashback disponible (85% du total)
        uint256 lastDepositTime;   // Timestamp du dernier dépôt
        string tier;              // Niveau: "Bronze", "Silver", "Gold", "Diamond"
        bool isActive;            // Statut actif/inactif
    }
    
    // Mapping tokenId => CashCard data
    mapping(uint256 => CashCard) public cashCards;
    
    // Mapping user address => tokenId (un NFT par utilisateur)
    mapping(address => uint256) public userToTokenId;
    
    // Mapping user => has NFT
    mapping(address => bool) public hasNFT;
    
    // Events
    event CashCardMinted(address indexed user, uint256 indexed tokenId, uint256 amount);
    event CashCardRecharged(address indexed user, uint256 indexed tokenId, uint256 amount);
    event CashbackUsed(address indexed user, uint256 indexed tokenId, uint256 amount);
    
    // Seuils pour les tiers (en wei)
    uint256 public constant BRONZE_THRESHOLD = 0.1 ether;   // ~100€
    uint256 public constant SILVER_THRESHOLD = 0.5 ether;   // ~500€
    uint256 public constant GOLD_THRESHOLD = 1 ether;       // ~1000€
    uint256 public constant DIAMOND_THRESHOLD = 5 ether;    // ~5000€
    
    // Pourcentage de cashback (85%)
    uint256 public constant CASHBACK_PERCENTAGE = 85;
    
    constructor() ERC721("CashCard", "CASH") Ownable(msg.sender) {}
    
    /**
     * @dev Mint un nouveau CashCard NFT ou recharge celui existant
     */
    function mintOrRecharge() public payable {
        require(msg.value > 0, "Must send ETH to mint/recharge");
        
        if (hasNFT[msg.sender]) {
            // Recharge du NFT existant
            _rechargeCashCard(msg.sender, msg.value);
        } else {
            // Mint nouveau NFT
            _mintNewCashCard(msg.sender, msg.value);
        }
    }
    
    /**
     * @dev Mint un nouveau CashCard NFT
     */
    function _mintNewCashCard(address user, uint256 amount) private {
        uint256 tokenId = _tokenIdCounter;
        _tokenIdCounter++;
        
        // Calcul du cashback (85%)
        uint256 cashbackAmount = (amount * CASHBACK_PERCENTAGE) / 100;
        
        // Transfert immédiat de 85% au owner pour conversion EUR et crédit carte bancaire
        (bool success, ) = payable(owner()).call{value: cashbackAmount}("");
        require(success, "Cashback transfer failed");
        
        // Détermination du tier
        string memory tier = _getTier(amount);
        
        // Création du CashCard (cashbackBalance = 0 car déjà transféré)
        cashCards[tokenId] = CashCard({
            totalDeposited: amount,
            cashbackBalance: 0, // Cashback déjà transféré au owner
            lastDepositTime: block.timestamp,
            tier: tier,
            isActive: true
        });
        
        // Mapping user <=> tokenId
        userToTokenId[user] = tokenId;
        hasNFT[user] = true;
        
        // Mint du NFT
        _safeMint(user, tokenId);
        
        // Set metadata URI (sera généré côté backend)
        string memory tokenURI = _generateTokenURI(tokenId);
        _setTokenURI(tokenId, tokenURI);
        
        emit CashCardMinted(user, tokenId, amount);
    }
    
    /**
     * @dev Recharge un CashCard existant
     */
    function _rechargeCashCard(address user, uint256 amount) private {
        uint256 tokenId = userToTokenId[user];
        CashCard storage card = cashCards[tokenId];
        
        // Calcul du nouveau cashback
        uint256 newCashback = (amount * CASHBACK_PERCENTAGE) / 100;
        
        // Transfert immédiat de 85% au owner pour conversion EUR et crédit carte bancaire
        (bool success, ) = payable(owner()).call{value: newCashback}("");
        require(success, "Cashback transfer failed");
        
        // Mise à jour des données (cashbackBalance reste à 0)
        card.totalDeposited += amount;
        card.lastDepositTime = block.timestamp;
        card.tier = _getTier(card.totalDeposited);
        
        // Mise à jour des métadonnées
        string memory newTokenURI = _generateTokenURI(tokenId);
        _setTokenURI(tokenId, newTokenURI);
        
        emit CashCardRecharged(user, tokenId, amount);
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
     */
    function _getTier(uint256 totalAmount) private pure returns (string memory) {
        if (totalAmount >= DIAMOND_THRESHOLD) return "Diamond";
        if (totalAmount >= GOLD_THRESHOLD) return "Gold";
        if (totalAmount >= SILVER_THRESHOLD) return "Silver";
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
     * @dev Retrait des fonds restants (owner only) - normalement les 15% qui restent
     */
    function withdraw() public onlyOwner {
        uint256 balance = address(this).balance;
        require(balance > 0, "No funds to withdraw");
        
        (bool success, ) = payable(owner()).call{value: balance}("");
        require(success, "Withdrawal failed");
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