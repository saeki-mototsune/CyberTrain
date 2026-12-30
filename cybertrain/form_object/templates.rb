require "cybertrain/template/form_builder"
require "cybertrain/template/helpers"
require "cybertrain/template/interpreter"

# Form objects in templates. The core knows records alone and has a stub, or
# the records' half, of each method here; this file, loaded with
# cybertrain/form_object, takes their place, so that a program without form
# objects has none of it.
module Cybertrain
  # Reopened: form_with and fields_for of a form object.
  class FormBuilder
    # The name that a record's fields stand under: a model's key, and a form
    # object's as Rails' param_key ("form/import" is form_import).
    # @api private
    def self.param_key(model, key)
      case model
      when FormObject then key.tr("/", "_")
      else key
      end
    end

    # The form object given to fields_for.
    # @api private
    def self.other_record__form(given)
      case given
      when FormObject then given
      else raise ArgumentError, "fields_for expects a record, got #{FormBuilder.value_text(given)}"
      end
    end

    # The builders of a form object with a writer `name_attributes=`: one for
    # each object of an Array, named <scope>[name_attributes][i], else one
    # named <scope>[name_attributes], and none for nil, as in Rails.
    # @api private
    def nested_builders__form(name, args)
      model = @model
      out = Array.new(0) { FormBuilder.new(nil, "") }
      return out if model.nil?

      base = field_name("#{name}_attributes")
      kept = model.nested_records__nested(name)
      given = args.size > 1 ? args[1] : kept
      listed = false
      case kept
      when Array then listed = true
      end
      case given
      when nil then return out
      when Array
        given.each_with_index { |item, i| out << nested_builder__form(item, "#{base}[#{i}]") }
      else out << nested_builder__form(given, listed ? "#{base}[0]" : base)
      end
      out
    end

    # @api private
    def nested_builder__form(item, scope)
      case item
      when Cybertrain::Model
        builder = FormBuilder.new(item, scope)
        builder.nested_record_id!(item.persisted? ? item.id : 0)
        builder
      when FormObject
        builder = FormBuilder.new(item, scope)
        if item.persisted?
          id = (item.to_key || [0])[0]
          case id
          when Integer then builder.nested_record_id!(id)
          else raise ArgumentError, "fields_for: the id of a saved #{item.model_name} has to be an Integer"
          end
        end
        builder
      else raise ArgumentError, "fields_for expects a record, got #{FormBuilder.value_text(item)}"
      end
    end

    private

    def read_value(sym)
      model = @model
      case model
      when nil then nil
      # Its public methods alone, whatever a class above it shows.
      when FormObject then model.call_view_method(sym)
      else
        value = model.read_attribute(sym)
        value.nil? ? model.call_view_method(sym) : value
      end
    end
  end

  module Template
    # Reopened: the helpers that take a form object where they take a record.
    class Helpers
      # @api private
      def record_of__form(value)
        case value
        when FormObject then value
        end
      end

      # form_imports_path of a Form::Import; form_import_path(id) of one that
      # says it is persisted.
      # @api private
      def path_of__form(target, options)
        case target
        when FormObject
          key = Html.dom_key(model_key(target))
          id = target.to_param
          return named_path__routes("#{key}_path", ["#{id}"], options) if target.persisted? && !id.nil?

          return named_path__routes("#{route_key_of(key)}_path", [], options)
        end
        ""
      end

      # "new_form_import", or "form_import_3" of a form object with an id.
      # @api private
      def dom_id_of__form(target, prefix)
        case target
        when FormObject
          key = Html.dom_key(model_key(target))
          id = target.to_key
          return Html.dom_id_of(key, 0, prefix) if id.nil?

          text = id.map { |part| "#{part}" }.join("_")
          return prefix.empty? ? "#{key}_#{text}" : "#{prefix}_#{key}_#{text}"
        end
        ""
      end
    end

    # Reopened: a method called on a form object.
    class Interpreter
      # A form object answers its public methods without a parameter.
      # @api private
      def other_method__form(recv, name_sym, name_str, args, kwargs, block, env, node)
        case recv
        when FormObject
          fail_at(node, "#{name_str} of #{recv.class.name} takes no argument in a template") unless args.empty?
          return recv.errors if name_sym == :errors

          value = recv.call_view_method(name_sym)
          undefined(node, name_str, recv.class.name) if value.nil? && !recv.attribute_or_method?(name_sym)
          no_block(node, type_name(recv), name_str) unless block.nil?
          return value
        end
        object_method(recv, name_sym, name_str, args, kwargs, block, env, node)
      end
    end
  end
end
