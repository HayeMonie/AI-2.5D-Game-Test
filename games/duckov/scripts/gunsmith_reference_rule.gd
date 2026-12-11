extends RefCounted
## Game-only projection for the enabled M4. The proposed *server build*, never a
## caller-supplied context/verdict, determines which attested reference row applies.
const Rules := preload("res://games/duckov/data/visuals/eft_catalog_pilot/hybrid_rule_v1.tres")
const POLICY_SHA := "121b9c8fafcdc189cbf12a83b6dff139202f2694918b4bf832d53f49e73cd848"
const CANDIDATE := "scope_reddot"
const SUPPORT := "optic_ref_base"
const MuzzleRules := preload("res://games/duckov/data/visuals/eft_catalog_pilot/muzzle_rule_v1.tres")
const MUZZLE_SHA := "07791508d15e2ac687ee9556ef9ca87da7874527b913370851d92e47a7db2532"
const SUPPRESSOR := "muzzle_ar_sil_1"
const MUZZLE_LINK := "muzzle_ref_link"
static var _policy: Dictionary = {}
static var _muzzle: Dictionary = {}

static func validate(build) -> Dictionary:
	if build.data.reference_policy != "eft_m4_optic_v1":
		return {}
	var wants_sample := false
	var has_support := false
	var wants_muzzle := false
	var has_link := false
	for a in build.mounted_list():
		wants_sample = wants_sample or a.id == CANDIDATE
		has_support = has_support or a.id == SUPPORT
		wants_muzzle = wants_muzzle or a.id == SUPPRESSOR
		has_link = has_link or a.id == MUZZLE_LINK
	var muzzle_result := _muzzle_check(build.data.id,has_link) if wants_muzzle else {}
	if muzzle_result.get("ok",true)==false:
		return muzzle_result
	if not wants_sample:
		return muzzle_result
	if _policy.is_empty() and Rules.payload.sha256_text() == POLICY_SHA:
		var decoded: Variant = JSON.parse_string(Rules.payload)
		if decoded is Dictionary:
			_policy = decoded
	var context := "witnessed" if has_support else "default"
	var proof: Dictionary = _policy.get("contexts",{}).get(context,{})
	var ok: bool = not proof.is_empty() and build.data.id == _policy.get("host") and _policy.get("schema") == 1 \
		and _policy.get("candidate") == CANDIDATE and _policy.get("support") == SUPPORT \
		and proof.get("parent_present") == has_support and proof.get("accepts") == true \
		and proof.get("conflict_free") == true and proof.get("linked_parent") == _policy.get("source_support") \
		and int(proof.get("matching_parents",0)) > 0
	var msg := "EFT 参考规则通过" if ok else ("此配置不支持该瞄具：缺少关联底座" if not has_support and not proof.is_empty() else "当前配置缺少可核验的参考规则")
	var result := {"ok":ok,"message":msg,"context":context,"preset":proof.get("preset_id",""),"policy_sha256":POLICY_SHA}
	if not muzzle_result.is_empty():result["muzzle"]=muzzle_result
	return result

static func _muzzle_check(host: String, linked: bool) -> Dictionary:
	if _muzzle.is_empty() and MuzzleRules.payload.sha256_text()==MUZZLE_SHA:
		var parsed: Variant=JSON.parse_string(MuzzleRules.payload)
		if parsed is Dictionary:_muzzle=parsed
	var context:="witnessed" if linked else "default"
	var proof:Dictionary=_muzzle.get("contexts",{}).get(context,{})
	var ok:bool=linked and host==_muzzle.get("host") and _muzzle.get("candidate")==SUPPRESSOR and _muzzle.get("context_item")==MUZZLE_LINK and proof.get("source_parent_present")==true and proof.get("allows")==true and proof.get("conflict_free")==true
	return {"ok":ok,"context":context,"message":"EFT 枪口参考规则通过" if ok else ("当前配装缺少消音器的参考接口" if not linked and not proof.is_empty() else "枪口配置没有可核验的参考记录"),"preset":proof.get("preset",""),"policy_sha256":MUZZLE_SHA}
