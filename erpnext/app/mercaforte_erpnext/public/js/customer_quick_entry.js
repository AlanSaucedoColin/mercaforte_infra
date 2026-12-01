frappe.provide("mercaforte_erpnext.customer_location");

(() => {
	const state_field = "custom_mercaforte_state";
	const municipality_field = "custom_mercaforte_municipality";

	function configure_municipality(control, get_state) {
		control.get_query = () => ({ filters: { state: get_state() || "00" } });
		if (control instanceof frappe.ui.form.ControlLinkCombobox) return;

		// Classic Link can receive a previous state's search after the state changed.
		// INEGI's first two municipality digits always identify its state.
		const merge_duplicates = control.merge_duplicates.bind(control);
		control.merge_duplicates = (rows) => {
			const prefix = get_state();
			return merge_duplicates(rows.filter((row) => prefix && row.value.startsWith(prefix)));
		};
	}

	function state_changed(control, state_value, municipality_value, clear_municipality) {
		if (control.combobox?.is_open) control.combobox.close("escape");
		if (control.$input?.cache) control.$input.cache = {};
		if (control.awesomplete) {
			control.awesomplete.list = [];
			control.awesomplete.close();
		}
		if (municipality_value && (!state_value || !municipality_value.startsWith(state_value))) {
			return clear_municipality();
		}
	}

	Object.assign(mercaforte_erpnext.customer_location, { configure_municipality, state_changed });

	// ERPNext supplies the address/contact fields and the native Edit Full Form action.
	frappe.ui.form.CustomerQuickEntryForm = class extends frappe.ui.form.CustomerQuickEntryForm {
		render_dialog() {
			super.render_dialog();
			const state = this.fields_dict[state_field];
			const town = this.fields_dict[municipality_field];
			if (!state || !town) return;

			configure_municipality(town, () => this.doc[state_field]);
			// Keep the existing Link control callbacks. The dialog can replace
			// DocField metadata while refreshing, so bind to this control instance.
			const after_set_value = state.after_set_value.bind(state);
			state.after_set_value = () => {
				after_set_value();
				this.refresh_dependency();
				return state_changed(town, this.doc[state_field], this.doc[municipality_field],
					() => this.set_value(municipality_field, ""));
			};
		}
	};
})();
