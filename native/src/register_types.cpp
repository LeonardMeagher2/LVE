#include "register_types.h"

#include "lve_native.h"

#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/geometry2d.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/memory.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

static LVENative *lve_native_singleton = nullptr;

void initialize_lve_native(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(LVENative);
	lve_native_singleton = memnew(LVENative);
	Engine::get_singleton()->register_singleton("LVENative", lve_native_singleton);
	Geometry2D::get_singleton();
}

void uninitialize_lve_native(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	Engine::get_singleton()->unregister_singleton("LVENative");
	memdelete(lve_native_singleton);
	lve_native_singleton = nullptr;
}

extern "C" {
GDExtensionBool GDE_EXPORT lve_native_init(GDExtensionInterfaceGetProcAddress p_get_proc_address, const GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_lve_native);
	init_obj.register_terminator(uninitialize_lve_native);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
