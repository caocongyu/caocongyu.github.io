# Palkeoramix decompiler. 

const proxiableUUID = 0xfe360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382b

def storage:
  stor0 is uint8 at storage 0
  stor0 is uint8 at storage 0 offset 8
  owner is address at storage 51
  stor201 is uint64 at storage 201 offset 160
  stor201 is address at storage 201
  stor4910 is uint8 at storage 0x4910fdfa16fed3260ed0e7147f7cc6da11a60208b5b9406d12a635614ffd9143
  storFE36 is address at storage 0xfe360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382b

def owner(): # not payable
  return owner

#
#  Regular functions
#

def _fallback(?) payable: # default function
  revert

def unknownf502ea0c(): # not payable
  return address(stor201.field_0), uint64(stor201.field_160)

def renounceOwnership(): # not payable
  if owner != caller:
      revert with 0, 'Ownable: caller is not the owner'
  owner = 0
  log OwnershipTransferred(
        address previousOwner=owner,
        address newOwner=0)

def transferOwnership(address newOwner): # not payable
  require calldata.size - 4 >=′ 32
  require newOwner == newOwner
  if owner != caller:
      revert with 0, 'Ownable: caller is not the owner'
  if not newOwner:
      revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Ownable: new owner is the zero address'
  owner = newOwner
  log OwnershipTransferred(
        address previousOwner=owner,
        address newOwner=newOwner)

def upgradeTo(address newImplementation): # not payable
  require calldata.size - 4 >=′ 32
  require newImplementation == newImplementation
  if not this.address - 0xa5fb50a6e59ce0d139bd1bf1b85ac06be30ae1db:
      revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Function must be called through delegatecall'
  if storFE36 != 0xa5fb50a6e59ce0d139bd1bf1b85ac06be30ae1db:
      revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Function must be called through active proxy'
  if owner != caller:
      revert with 0, 'Ownable: caller is not the owner'
  if stor4910:
      if not ext_code.size(newImplementation):
          revert with 0, 'ERC1967: new implementation is not a contract'
      storFE36 = newImplementation
  else:
      static call newImplementation.proxiableUUID() with:
              gas gas_remaining wei
      if not ext_call.success:
          revert with 0, 'ERC1967Upgrade: new implementation is not UUPS'
      require return_data.size >=′ 32
      if ext_call.return_data[0] != 0xfe360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382b:
          revert with 0, 'ERC1967Upgrade: unsupported proxiableUUID'
      if not ext_code.size(newImplementation):
          revert with 0, 'ERC1967: new implementation is not a contract'
      storFE36 = newImplementation
      log Upgraded(address implementation=newImplementation)

def initialize(): # not payable
  if uint8(stor0.field_8):
      if ext_code.size(this.address):
          revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Initializable: contract is already initialized'
      if uint8(stor0.field_0) != 1:
          revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Initializable: contract is already initialized'
  else:
      if uint8(stor0.field_0) >= 1:
          if ext_code.size(this.address):
              revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Initializable: contract is already initialized'
          if uint8(stor0.field_0) != 1:
              revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Initializable: contract is already initialized'
  uint8(stor0.field_0) = 1
  if not uint8(stor0.field_8):
      uint8(stor0.field_8) = 1
      revert with 0x8c379a000000000000000000000000000000000000000000000000000000000, 'Initializable: contract is not initializing'
  owner = caller
  log OwnershipTransferred(
        address previousOwner=owner,
        address newOwner=caller)
  owner = tx.origin
  log OwnershipTransferred(
        address previousOwner=owner,
        address newOwner=tx.origin)

def validateUserOp(UserOperation userOp): # selector 0x8393db0b，即 IUserOperationValidator.validateUserOp
  require calldata.size - 4 >=′ 32
  require cd[4] <= LOCK8605463013()
  require calldata.size + -cd[4] - 4 >=′ 352
  require ('cd', 4).length == address(('cd', 4).length)
  require ('cd', 4)[1] <′ calldata.size + -cd[4] - 35
  require cd[(cd[4] + ('cd', 4)[1] + 4)] <= LOCK8605463013()
  require cd[4] + ('cd', 4)[1] + 36 <=′ calldata.size - cd[(cd[4] + ('cd', 4)[1] + 4)]
  require ('cd', 4)[2] <′ calldata.size + -cd[4] - 35
  require cd[(cd[4] + ('cd', 4)[2] + 4)] <= LOCK8605463013()
  require cd[4] + ('cd', 4)[2] + 36 <=′ calldata.size - cd[(cd[4] + ('cd', 4)[2] + 4)]
  require ('cd', 4)[8] <′ calldata.size + -cd[4] - 35
  require cd[(cd[4] + ('cd', 4)[8] + 4)] <= LOCK8605463013()
  require cd[4] + ('cd', 4)[8] + 36 <=′ calldata.size - cd[(cd[4] + ('cd', 4)[8] + 4)]
  require ('cd', 4)[9] <′ calldata.size + -cd[4] - 35
  require cd[(cd[4] + ('cd', 4)[9] + 4)] <= LOCK8605463013()
  require cd[4] + ('cd', 4)[9] + 36 <=′ calldata.size - cd[(cd[4] + ('cd', 4)[9] + 4)]
  static call address(('cd', 4).length).0xb6d5a063 with:
          gas gas_remaining wei
         args sha3(Mask(224, 32, '\x19Ethereum Signed Message:\n32') >> 32, sha3(address(('cd', 4).length), ('cd', 4)[0], sha3(call.data[cd[4] + ('cd', 4)[1] + 36 len cd[(cd[4] + ('cd', 4)[1] + 4)]]), sha3(call.data[cd[4] + ('cd', 4)[2] + 36 len cd[(cd[4] + ('cd', 4)[2] + 4)]]), ('cd', 4)[3], ('cd', 4)[4], ('cd', 4)[5], ('cd', 4)[6], ('cd', 4)[7], sha3(call.data[cd[4] + ('cd', 4)[8] + 36 len cd[(cd[4] + ('cd', 4)[8] + 4)]]))), Array(len=cd[(cd[4] + ('cd', 4)[9] + 4)], data=call.data[cd[4] + ('cd', 4)[9] + 36 len cd[(cd[4] + ('cd', 4)[9] + 4)]])
  if not ext_call.success:
      revert with ext_call.return_data[0 len return_data.size]
  require return_data.size >=′ 96
  require ext_call.return_data[0] == bool(ext_call.return_data[0])
  require ext_call.return_data[32] == ext_call.return_data[44 len 20]
  require ext_call.return_data[64] == ext_call.return_data[76 len 20]
  if -ext_call.return_data[44 len 20] + 0x828a30dd05fe26a7f633b2bcea71dfe10ccfa0a9:
      if -ext_call.return_data[44 len 20] + 0x9dbfccf9e524bc122c8c56ca8b21787829d40c73:
          return 0
  return 2

def upgradeToAndCall(address newImplementation, bytes data) payable: 
  require calldata.size - 4 >=′ 64
  require newImplementation == newImplementation
  require data <= LOCK8605463013()
  require data + 35 <′ calldata.size
  if data.length > LOCK8605463013():
      revert with 0, 65
  if ceil32(ceil32(data.length)) + 97 < 96 or ceil32(ceil32(data.length)) + 97 > LOCK8605463013():
      revert with 0, 65
  require data + data.length + 36 <= calldata.size
  mem[128 len data.length] = data[all]
  mem[data.length + 128] = 0
  if not this.address - 0xa5fb50a6e59ce0d139bd1bf1b85ac06be30ae1db:
      revert with 0, 'Function must be called through delegatecall'
  if storFE36 != 0xa5fb50a6e59ce0d139bd1bf1b85ac06be30ae1db:
      revert with 0, 'Function must be called through active proxy'
  if owner != caller:
      revert with 0, 'Ownable: caller is not the owner'
  if stor4910:
      if not ext_code.size(newImplementation):
          revert with 0, 'ERC1967: new implementation is not a contract'
      storFE36 = newImplementation
      stop
  static call newImplementation.proxiableUUID() with:
          gas gas_remaining wei
  mem[ceil32(ceil32(data.length)) + 97] = ext_call.return_data[0]
  if not ext_call.success:
      revert with 0, 'ERC1967Upgrade: new implementation is not UUPS'
  require return_data.size >=′ 32
  if ext_call.return_data[0] != 0xfe360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382b:
      revert with 0, 'ERC1967Upgrade: unsupported proxiableUUID'
  if not ext_code.size(newImplementation):
      revert with 0, 'ERC1967: new implementation is not a contract'
  storFE36 = newImplementation
  log Upgraded(address implementation=newImplementation)
  if not ext_code.size(newImplementation):
      revert with 0, 'Address: delegate call to non-contract'
  mem[ceil32(ceil32(data.length)) + ceil32(return_data.size) + 97 len ceil32(data.length)] = data[all], ext_call.return_data[data.length + -ceil32(ceil32(data.length)) + 31 len ceil32(data.length) - data.length]
  mem[data.length + ceil32(ceil32(data.length)) + ceil32(return_data.size) + 97] = 0
  delegate newImplementation.mem[ceil32(ceil32(data.length)) + ceil32(return_data.size) + 97 len 4] with:
       gas gas_remaining wei
      args mem[ceil32(ceil32(data.length)) + ceil32(return_data.size) + 101 len data.length - 4]
  if delegate.return_code:
      stop
  if not return_data.size:
      if data.length:
          revert with data[all]
      revert with 0, 
                  32,
                  39,
                  0xbc416464726573733a206c6f772d6c6576656c2064656c65676174652063616c6c206661696c65, mem[ceil32(ceil32(data.length)) + ceil32(return_data.size) + 168 len 25] >> 56,
                  0
  if return_data.size:
      revert with ext_call.return_data[0 len return_data.size]
  revert with 0, 
              32,
              39,
              0xbc416464726573733a206c6f772d6c6576656c2064656c65676174652063616c6c206661696c65, mem[ceil32(ceil32(data.length)) + ceil32(return_data.size) + ceil32(return_data.size) + 169 len 25] >> 56,
              0



