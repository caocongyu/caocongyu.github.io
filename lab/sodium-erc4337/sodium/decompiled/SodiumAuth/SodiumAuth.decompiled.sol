# Palkeoramix decompiler. 

def storage:
  owner is address at storage 0
  currentEpoch is uint256 at storage 1
  hashForEpoch is mapping of uint256 at storage 2
  epochForHash is mapping of uint256 at storage 3

def currentEpoch() payable: 
  return currentEpoch

def owner() payable: 
  return owner

def hashForEpoch(uint256 _param1) payable: 
  require calldata.size - 4 >=′ 32
  return hashForEpoch[_param1]

def epochForHash(bytes32 _param1) payable: 
  require calldata.size - 4 >=′ 32
  return epochForHash[_param1]

#
#  Regular functions
#

def _fallback(?) payable: # default function
  revert

def renounceOwnership() payable: 
  if owner != caller:
      revert with 0, 'Ownable: caller is not the owner'
  owner = 0
  log OwnershipTransferred(
        address previousOwner=owner,
        address newOwner=0)

def transferOwnership(address newOwner) payable: 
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

def transferOperatorship(bytes params) payable: 
  require calldata.size - 4 >=′ 32
  require params <= LOCK8605463013()
  require params + 35 <′ calldata.size
  require params.length <= LOCK8605463013()
  require params + params.length + 36 <= calldata.size
  if owner != caller:
      revert with 0, 'Ownable: caller is not the owner'
  mem[96] = params.length
  mem[128 len params.length] = params[all]
  mem[params.length + 128] = 0
  require params.length >=′ 96
  _5 = mem[128]
  require mem[128] <= LOCK8605463013()
  require mem[128] + 159 <′ params.length + 128
  _6 = mem[mem[128] + 128]
  if mem[mem[128] + 128] > LOCK8605463013():
      revert with 0, 65
  if ceil32(32 * mem[mem[128] + 128]) + 129 < 128 or ceil32(params.length) + ceil32(32 * mem[mem[128] + 128]) + 129 > LOCK8605463013():
      revert with 0, 65
  mem[64] = ceil32(params.length) + ceil32(32 * mem[mem[128] + 128]) + 129
  mem[ceil32(params.length) + 128] = mem[mem[128] + 128]
  require _5 + (32 * _6) + 64 <= params.length + 32
  s = ceil32(params.length) + 160
  idx = _5 + 160
  while idx < _5 + (32 * _6) + 160:
      require mem[idx] == mem[idx + 12 len 20]
      mem[s] = mem[idx]
      s = s + 32
      idx = idx + 32
      continue 
  _47 = mem[160]
  require mem[160] <= LOCK8605463013()
  require mem[160] + 159 <′ params.length + 128
  _49 = mem[mem[160] + 128]
  if mem[mem[160] + 128] > LOCK8605463013():
      revert with 0, 65
  _50 = mem[64]
  if mem[64] + ceil32(32 * mem[mem[160] + 128]) + 1 < mem[64] or mem[64] + ceil32(32 * mem[mem[160] + 128]) + 1 > LOCK8605463013():
      revert with 0, 65
  mem[64] = mem[64] + ceil32(32 * mem[mem[160] + 128]) + 1
  mem[_50] = mem[mem[160] + 128]
  require _47 + (32 * _49) + 64 <= params.length + 32
  mem[_50 + 32 len ceil32(32 * _49)] = mem[_47 + 160 len ceil32(32 * _49)]
  _87 = mem[192]
  if not Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]:
      revert with InvalidOperators()
  if not Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]:
      revert with 0, 50
  if not mem[ceil32(params.length) + 172 len 20]:
      revert with InvalidOperators()
  idx = 1
  s = mem[ceil32(params.length) + 160]
  while idx < Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]:
      if idx >= Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]:
          revert with 0, 50
      if address(s) >= mem[(32 * idx) + ceil32(params.length) + 172 len 20]:
          revert with InvalidOperators()
      if not idx + 1:
          revert with 0, 17
      idx = idx + 1
      s = mem[(32 * idx) + ceil32(params.length) + 160]
      continue 
  if _49 != Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]:
      revert with InvalidWeights()
  idx = 0
  s = 0
  while idx < _49:
      if idx >= _49:
          revert with 0, 50
      _147 = mem[(32 * idx) + _50 + 32]
      if s > mem[(32 * idx) + _50 + 32] + s:
          revert with 0, 17
      if not idx + 1:
          revert with 0, 17
      idx = idx + 1
      s = mem[(32 * idx) + _50 + 32] + s
      continue 
  if not mem[192]:
      revert with InvalidThreshold()
  if _147 * _49 < mem[192]:
      revert with InvalidThreshold()
  if epochForHash[params[all]]:
      revert with DuplicateOperators()
  if 1 > currentEpoch + 1:
      revert with 0, 17
  currentEpoch++
  hashForEpoch[stor1 + 1] = sha3(params[all])
  mem[0] = sha3(params[all])
  mem[32] = 3
  epochForHash[params[all]] = currentEpoch + 1
  _159 = mem[64]
  mem[mem[64]] = 96
  _160 = Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]
  mem[mem[64] + 96] = Mask(8 * -ceil32(params.length) + params.length + 32, 0, 0), mem[params.length + 160 len -params.length + ceil32(params.length)]
  idx = 0
  s = ceil32(params.length) + 160
  t = mem[64] + 128
  while idx < _160:
      mem[t] = mem[s + 12 len 20]
      idx = idx + 1
      s = s + 32
      t = t + 32
      continue 
  mem[mem[64] + 32] = (32 * _160) + 128
  _165 = mem[_50]
  mem[_159 + (32 * _160) + 128] = mem[_50]
  mem[_159 + (32 * _160) + 160 len 32 * _165] = mem[_50 + 32 len 32 * _165]
  mem[_159 + 64] = _87
  log OperatorshipTransferred(address[] newOperators, uint256[] newWeights, uint256 newThreshold):
                              mem[mem[64] len _159 + (32 * _160) + (32 * _165) + -mem[64] + 160],

def verifyProof(bytes32 messageHash, bytes proof) payable:  # selector 0x48203b07，即 ISodiumAuth.verifyProof
  require calldata.size - 4 >=′ 64
  require cd[36] <= LOCK8605463013()
  require cd[36] + 35 <′ calldata.size
  require ('cd', 36).length <= LOCK8605463013()
  require cd[36] + ('cd', 36).length + 36 <= calldata.size
  require ('cd', 36).length >=′ 128
  require ('cd', 36)[0] <= LOCK8605463013()
  require cd[36] + ('cd', 36)[0] + 67 <′ cd[36] + ('cd', 36).length + 36
  if cd[(cd[36] + ('cd', 36)[0] + 36)] > LOCK8605463013():
      revert with 0, 65
  if ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97 < 96 or ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97 > LOCK8605463013():
      revert with 0, 65
  mem[96] = cd[(cd[36] + ('cd', 36)[0] + 36)]
  require ('cd', 36)[0] + (32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 68 <= ('cd', 36).length + 36
  s = 128
  idx = cd[36] + ('cd', 36)[0] + 68
  while idx < cd[36] + ('cd', 36)[0] + (32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 68:
      require cd[idx] == address(cd[idx])
      mem[s] = cd[idx]
      s = s + 32
      idx = idx + 32
      continue 
  require ('cd', 36)[1] <= LOCK8605463013()
  require cd[36] + ('cd', 36)[1] + 67 <′ cd[36] + ('cd', 36).length + 36
  if cd[(cd[36] + ('cd', 36)[1] + 36)] > LOCK8605463013():
      revert with 0, 65
  if ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 98 < 97 or ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 98 > LOCK8605463013():
      revert with 0, 65
  mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97] = cd[(cd[36] + ('cd', 36)[1] + 36)]
  require ('cd', 36)[1] + (32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 68 <= ('cd', 36).length + 36
  idx = cd[36] + ('cd', 36)[1] + 68
  s = ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129
  while idx < cd[36] + ('cd', 36)[1] + (32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 68:
      mem[s] = cd[idx]
      idx = idx + 32
      s = s + 32
      continue 
  require ('cd', 36)[3] <= LOCK8605463013()
  require cd[36] + ('cd', 36)[3] + 67 <′ cd[36] + ('cd', 36).length + 36
  if cd[(cd[36] + ('cd', 36)[3] + 36)] > LOCK8605463013():
      revert with 0, 65
  if ceil32(32 * cd[(cd[36] + ('cd', 36)[3] + 36)]) + 99 < 98 or ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[3] + 36)]) + 99 > LOCK8605463013():
      revert with 0, 65
  mem[64] = ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[3] + 36)]) + 99
  mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 98] = cd[(cd[36] + ('cd', 36)[3] + 36)]
  require ('cd', 36)[3] + (32 * cd[(cd[36] + ('cd', 36)[3] + 36)]) + 68 <= ('cd', 36).length + 36
  idx = cd[36] + ('cd', 36)[3] + 68
  s = ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 130
  while idx < cd[36] + ('cd', 36)[3] + (32 * cd[(cd[36] + ('cd', 36)[3] + 36)]) + 68:
      require cd[idx] <= LOCK8605463013()
      require cd[36] + ('cd', 36)[3] + cd[idx] + 99 <′ cd[36] + ('cd', 36).length + 36
      if cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)] > LOCK8605463013():
          revert with 0, 65
      _153 = mem[64]
      if mem[64] + ceil32(ceil32(cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)])) + 1 < mem[64] or mem[64] + ceil32(ceil32(cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)])) + 1 > LOCK8605463013():
          revert with 0, 65
      mem[64] = mem[64] + ceil32(ceil32(cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)])) + 1
      mem[_153] = cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)]
      require ('cd', 36)[3] + cd[idx] + cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)] + 100 <= ('cd', 36).length + 36
      mem[_153 + 32 len cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)]] = call.data[cd[36] + ('cd', 36)[3] + cd[idx] + 100 len cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)]]
      mem[_153 + cd[(cd[36] + ('cd', 36)[3] + cd[idx] + 68)] + 32] = 0
      mem[s] = _153
      idx = idx + 32
      s = s + 32
      continue 
  mem[mem[64] + 32] = 96
  _152 = mem[96]
  mem[mem[64] + 128] = mem[96]
  idx = 0
  s = 128
  t = mem[64] + 160
  while idx < _152:
      mem[t] = mem[s + 12 len 20]
      idx = idx + 1
      s = s + 32
      t = t + 32
      continue 
  mem[mem[64] + 64] = (32 * _152) + 128
  _199 = mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97]
  mem[mem[64] + (32 * _152) + 160] = mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97]
  mem[mem[64] + (32 * _152) + 192 len 32 * _199] = mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129 len 32 * _199]
  mem[mem[64] + 96] = ('cd', 36)[2]
  _245 = mem[64]
  mem[mem[64]] = (32 * _152) + (32 * _199) + 160
  mem[64] = mem[64] + (32 * _152) + (32 * _199) + 192
  mem[0] = sha3(mem[_245 + 32 len mem[_245]])
  mem[32] = 3
  _248 = sha3(mem[0], 3)
  if not epochForHash[mem[0]]:
      revert with InvalidOperators()
  if currentEpoch - epochForHash[mem[0]] > currentEpoch:
      revert with 0, 17
  if currentEpoch - epochForHash[mem[0]] >= 16:
      revert with InvalidOperators()
  _253 = mem[96]
  _254 = mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 98]
  idx = 0
  s = 0
  t = 0
  while idx < _254:
      if idx >= mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 98]:
          revert with 0, 50
      if -mem[mem[(32 * idx) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 130]] + 65:
          revert with 0, 'ECDSA: invalid signature length'
      _292 = mem[mem[(32 * idx) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 130] + 32]
      _293 = mem[mem[(32 * idx) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 130] + 64]
      if mem[mem[(32 * idx) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + ceil32(32 * cd[(cd[36] + ('cd', 36)[1] + 36)]) + 130] + 64] > 0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0:
          revert with 0, 'ECDSA: invalid signature 's' value'
      _295 = mem[64]
      mem[mem[64]] = 0
      mem[64] = mem[64] + 32
      mem[_295 + 32] = cd[4]
      mem[_295 + 64] = 0
      mem[_295 + 96] = _292
      mem[_295 + 128] = _293
      signer = erecover(cd[4], 0, _292, _293) # precompiled
      mem[_295] = signer
      if not erecover.result:
          revert with ext_call.return_data[0 len return_data.size]
      if not address(signer):
          revert with 0, 'ECDSA: invalid signature'
      if var99004 >= _253:
          if not var99004 - _253:
              revert with MalformedSigners()
          if var99004 >= mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97]:
              revert with 0, 50
          if s > mem[(32 * var99004) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s:
              revert with 0, 17
          if mem[(32 * var99004) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s >= ('cd', 36)[2]:
              return (currentEpoch == stor[_248])
          if not var99004 + 1:
              revert with 0, 17
          if not idx + 1:
              revert with 0, 17
          idx = idx + 1
          s = mem[(32 * var99004) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s
          t = var99004 + 1
          continue 
      if var101005 >= mem[96]:
          revert with 0, 50
      if not var105001:
          if not var105005 - _253:
              revert with MalformedSigners()
          if var105005 >= mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97]:
              revert with 0, 50
          if s > mem[(32 * var105005) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s:
              revert with 0, 17
          if mem[(32 * var105005) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s >= ('cd', 36)[2]:
              return (currentEpoch == stor[_248])
          if not var105005 + 1:
              revert with 0, 17
          if not idx + 1:
              revert with 0, 17
          idx = idx + 1
          s = mem[(32 * var105005) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s
          t = var105005 + 1
          continue 
      if not var109001 + 1:
          revert with 0, 17
      if var115004 >= _253:
          if not var115004 - _253:
              revert with MalformedSigners()
          if var115004 >= mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97]:
              revert with 0, 50
          if s > mem[(32 * var115004) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s:
              revert with 0, 17
          if mem[(32 * var115004) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s >= ('cd', 36)[2]:
              return (currentEpoch == stor[_248])
          if not var115004 + 1:
              revert with 0, 17
          if not idx + 1:
              revert with 0, 17
          idx = idx + 1
          s = mem[(32 * var115004) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s
          t = var115004 + 1
          continue 
      if var117005 >= mem[96]:
          revert with 0, 50
      if var121001:
          ...  # Decompilation aborted, sorry: ("decompilation didn't finish",)
      if not var121005 - _253:
          revert with MalformedSigners()
      if var121005 >= mem[ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 97]:
          revert with 0, 50
      if s > mem[(32 * var121005) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s:
          revert with 0, 17
      if mem[(32 * var121005) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s >= ('cd', 36)[2]:
          return (currentEpoch == stor[_248])
      if not var121005 + 1:
          revert with 0, 17
      if not idx + 1:
          revert with 0, 17
      idx = idx + 1
      s = mem[(32 * var121005) + ceil32(32 * cd[(cd[36] + ('cd', 36)[0] + 36)]) + 129] + s
      t = var121005 + 1
      continue 
  revert with LowSignaturesWeight()


